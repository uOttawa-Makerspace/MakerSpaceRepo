# frozen_string_literal: true

require "rails_helper"

# The proposal lists (the member's own on /project_proposals/user_projects, and the assigned and completed lists)
# show each proposal's categories, in the order they were added. The categories are loaded once for each list, so
# the number of queries does not grow with the proposals. The counts start at two proposals: with one, the query
# cache can hide a repeated read.
RSpec.describe "Project proposal lists: categories", type: :request, mutant_expression: "ProjectProposalsController*" do
  include ContentSpecHelpers

  let(:member) { create(:user, :regular_user) }

  def proposals!(count, *traits, user: member)
    Array.new(count) do
      create(:project_proposal, *traits, user: user).tap do |proposal|
        %w[Wood Laser].each { |name| proposal.categories.create!(name: "#{name} #{proposal.id}") }
      end
    end
  end

  # Each row's title and categories, per table.
  def listed
    Nokogiri::HTML(response.body).css("table").map do |table|
      columns = table.css("thead th").map { |th| th.text.squish }
      table.css("tbody tr").map do |row|
        cells = row.css("td").map { |td| td.text.squish }
        [cells[columns.index("Title")], cells[columns.index("Categories")]]
      end
    end
  end

  # Proposals each made by a different member, so a per-row read of the proposer is not hidden by the query cache.
  def proposals_by_others!(count, *traits)
    Array.new(count) { proposals!(1, *traits, user: create(:user, :regular_user)).first }
  end

  def join!(proposals, user)
    proposals.each { |p| ProjectJoin.create!(project_proposal_id: p.id, user_id: user.id) }
  end

  def row(proposal) = [proposal.title, "Wood #{proposal.id} Laser #{proposal.id}"]

  def queries_for(path)
    get path
    count_queries { get path }
  end

  it "shows a member's pending and approved proposals with their categories in the order they were added",
     mutant_expression: "ProjectProposalsController#user_projects" do
    content_login!(member)
    pending = proposals!(1)
    approved = proposals!(1, :approved)

    get user_projects_project_proposals_path

    expect(response).to have_http_status(:ok)
    expect(listed).to eq([pending.map { |p| row(p) }, approved.map { |p| row(p) }])
  end

  it "shows an admin the assigned proposals with their categories",
     mutant_expression: "ProjectProposalsController#projects_assigned" do
    content_sign_in_as(:admin)
    assigned = proposals!(2, :joined, user: create(:user, :regular_user))

    get projects_assigned_project_proposals_path

    expect(listed).to eq([assigned.reverse.map { |p| row(p) }])
  end

  it "runs the same number of queries for two proposals in each of the member's lists as for five",
     mutant_expression: "ProjectProposalsController#user_projects" do
    content_login!(member)
    proposals!(2)
    proposals!(2, :approved)
    two = queries_for(user_projects_project_proposals_path)
    proposals!(3)
    proposals!(3, :approved)
    five = queries_for(user_projects_project_proposals_path)

    expect(listed.map(&:size)).to eq([5, 5])
    expect(five).to eq(two)
  end

  it "runs the same number of queries for two completed proposals as for five, for an admin",
     mutant_expression: "ProjectProposalsController#projects_completed" do
    content_sign_in_as(:admin)
    proposals!(2, :completed, user: create(:user, :regular_user))
    two = queries_for(projects_completed_project_proposals_path)
    proposals!(3, :completed, user: create(:user, :regular_user))
    five = queries_for(projects_completed_project_proposals_path)

    expect(listed.map(&:size)).to eq([5])
    expect(five).to eq(two)
  end

  # A member's rows link to the proposals they may open (their own and approved ones), which the page decides
  # without reading each proposer.
  it "runs the same number of queries for two proposals a member joined as for five",
     mutant_expression: "ProjectProposalsController#user_projects" do
    content_login!(member)
    join!(proposals_by_others!(2, :approved), member)
    two = queries_for(user_projects_project_proposals_path)
    join!(proposals_by_others!(3, :approved), member)
    five = queries_for(user_projects_project_proposals_path)

    expect(response).to have_http_status(:ok)
    expect(listed.map(&:size)).to eq([5])
    expect(five).to eq(two)
  end

  it "runs the same number of queries for two assigned proposals as for five, for a member",
     mutant_expression: "ProjectProposalsController#projects_assigned" do
    content_login!(member)
    proposals_by_others!(2, :joined)
    two = queries_for(projects_assigned_project_proposals_path)
    proposals_by_others!(3, :joined)
    five = queries_for(projects_assigned_project_proposals_path)

    expect(response).to have_http_status(:ok)
    expect(listed.map(&:size)).to eq([5])
    expect(five).to eq(two)
  end

  it "runs the same number of queries for two completed proposals as for five, for a member",
     mutant_expression: "ProjectProposalsController#projects_completed" do
    content_login!(member)
    proposals_by_others!(2, :completed)
    two = queries_for(projects_completed_project_proposals_path)
    proposals_by_others!(3, :completed)
    five = queries_for(projects_completed_project_proposals_path)

    expect(response).to have_http_status(:ok)
    expect(listed.map(&:size)).to eq([5])
    expect(five).to eq(two)
  end

  # An admin's rows also show the proposer and the reviewer.
  it "runs the same number of queries for two proposals in each of an admin's own lists as for five",
     mutant_expression: "ProjectProposalsController#user_projects" do
    admin = content_sign_in_as(:admin)
    join = ->(proposals) { proposals.each { |p| ProjectJoin.create!(project_proposal_id: p.id, user_id: admin.id) } }
    join.call(proposals!(2, :approved, user: member))
    proposals!(2, user: admin)
    proposals!(2, :approved, user: admin)
    two = queries_for(user_projects_project_proposals_path)
    join.call(proposals!(3, :approved, user: member))
    proposals!(3, user: admin)
    proposals!(3, :approved, user: admin)
    five = queries_for(user_projects_project_proposals_path)

    expect(listed.map(&:size)).to eq([5, 5, 5])
    expect(five).to eq(two)
  end

  it "runs the same number of queries for two assigned proposals as for five, for an admin",
     mutant_expression: "ProjectProposalsController#projects_assigned" do
    content_sign_in_as(:admin)
    proposals!(2, :joined, user: create(:user, :regular_user))
    two = queries_for(projects_assigned_project_proposals_path)
    proposals!(3, :joined, user: create(:user, :regular_user))
    five = queries_for(projects_assigned_project_proposals_path)

    expect(listed.map(&:size)).to eq([5])
    expect(five).to eq(two)
  end
end
