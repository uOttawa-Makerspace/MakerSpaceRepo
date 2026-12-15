# frozen_string_literal: true

require "rails_helper"

# The explore page, a project proposal's linked repositories and a user's liked repositories share the same
# sort options: newest first by default (also for an unknown or malformed sort), most likes, most makes, or
# most recently updated.
RSpec.describe "Repository sort order",
  type: :request,
  mutant_expression: ["RepositorySorting*", "SearchController*", "ProjectProposalsController*", "UsersController*"] do
  let(:owner) { create(:user, :regular_user) }
  let(:proposal) { create(:project_proposal, :approved, user: owner) }

  around { |example| travel_to(Time.zone.local(2026, 11, 14, 12)) { example.run } }

  let!(:repos) do
    {
      "Oldest Liked" => { like: 9, make: 1, created_at: 3.days.ago, updated_at: 3.days.ago },
      "Middle Made" => { like: 1, make: 9, created_at: 2.days.ago, updated_at: 2.days.ago },
      "Newest Plain" => { like: 0, make: 0, created_at: 1.day.ago, updated_at: 4.days.ago }
    }.map do |title, attrs|
      repo = create(:repository, owner: owner, title: title, share_type: "public", project_proposal_id: proposal.id)
      repo.tap { |r| r.update_columns(attrs) }
    end
  end

  def titles_in_order(body)
    repos.map(&:title).sort_by { |title| body.index(title) || raise("#{title} not listed") }
  end

  EXPECTED = {
    nil => ["Newest Plain", "Middle Made", "Oldest Liked"],
    "newest" => ["Newest Plain", "Middle Made", "Oldest Liked"],
    "most_likes" => ["Oldest Liked", "Middle Made", "Newest Plain"],
    "most_makes" => ["Middle Made", "Oldest Liked", "Newest Plain"],
    "recently_updated" => ["Middle Made", "Oldest Liked", "Newest Plain"],
    "unknown" => ["Newest Plain", "Middle Made", "Oldest Liked"],
    ["most_likes"] => ["Newest Plain", "Middle Made", "Oldest Liked"]
  }.freeze

  {
    "explore page" => ->(params) { get explore_path, params: params },
    "search page without a query" => ->(params) { get search_path, params: params },
    "project proposal page" => ->(params) { get project_proposal_path(proposal), params: params },
    "liked repositories page" => lambda do |params|
      repos.each { |repo| Like.create!(user_id: owner.id, repository_id: repo.id) }
      post login_authentication_path, params: { username_email: owner.username, password: "asa32A353#" }
      get likes_user_path(owner.username), params: params
    end
  }.each do |page, visit|
    describe page do
      EXPECTED.each do |sort, order|

        it "orders by #{sort.inspect}" do
          instance_exec(sort.nil? ? {} : { sort: sort }, &visit)

          expect(response).to have_http_status(:ok)
          expect(titles_in_order(response.body)).to eq(order)
        end
      end
    end
  end

  # With a search text the chosen sort orders the results; how close a title is to the text only breaks ties.
  describe "search page with a query", mutant_expression: "SearchController#search" do
    let!(:repos) do
      {
        "Lamp" => { like: 0, make: 0, created_at: 3.days.ago, updated_at: 4.days.ago },
        "Lamp Stand" => { like: 1, make: 9, created_at: 2.days.ago, updated_at: 2.days.ago },
        "Tall Lamp Stand Kit" => { like: 9, make: 1, created_at: 1.day.ago, updated_at: 3.days.ago }
      }.map do |title, attrs|
        create(:repository, owner: owner, title: title, share_type: "public").tap { |repo| repo.update!(attrs) }
      end
    end

    def card_titles
      Nokogiri::HTML(response.body).css(".card-body p.fw-bolder").map { |title| title.text.squish }
    end

    {
      nil => ["Tall Lamp Stand Kit", "Lamp Stand", "Lamp"],
      "newest" => ["Tall Lamp Stand Kit", "Lamp Stand", "Lamp"],
      "most_likes" => ["Tall Lamp Stand Kit", "Lamp Stand", "Lamp"],
      "most_makes" => ["Lamp Stand", "Tall Lamp Stand Kit", "Lamp"],
      "recently_updated" => ["Lamp Stand", "Tall Lamp Stand Kit", "Lamp"],
      "unknown" => ["Tall Lamp Stand Kit", "Lamp Stand", "Lamp"]
    }.each do |sort, order|
      it "orders the matches by #{sort.inspect}" do
        get search_path, params: { q: "Lamp", sort: sort }.compact

        expect(response).to have_http_status(:ok)
        expect(card_titles).to eq(order)
      end
    end

    it "puts the closest title first among matches the sort ranks equal" do
      repos.each { |repo| repo.update!(like: 5) }

      get search_path, params: { q: "Lamp", sort: "most_likes" }

      expect(card_titles).to eq(["Lamp", "Lamp Stand", "Tall Lamp Stand Kit"])
    end

    it "keeps the other filters and pages by 12" do
      12.times { |n| create(:repository, owner: owner, title: "Lamp Shade #{n}", share_type: "public") }

      get search_path, params: { q: "Lamp", sort: "most_makes", page: 2 }

      expect(card_titles.size).to eq(3)
    end
  end

  # The explore and search pages mark the sort applied, newest when none (or an unknown one) was asked for.
  describe "explore page sort control", mutant_expression: ["SearchController#explore", "SearchController#search"] do
    def checked_sorts
      Nokogiri::HTML(response.body).css("input[name=sort][checked]").map { |radio| radio["value"] }
    end

    {
      nil => "newest", "newest" => "newest", "most_likes" => "most_likes", "most_makes" => "most_makes",
      "recently_updated" => "recently_updated", "unknown" => "newest", ["most_likes"] => "newest"
    }.each do |sort, applied|
      it "marks #{applied} for #{sort.inspect}" do
        get explore_path, params: { sort: sort }.compact
        expect(checked_sorts).to eq([applied])

        get search_path, params: { q: "Liked", sort: sort }.compact
        expect(checked_sorts).to eq([applied])
      end
    end
  end

  describe "liked repositories page sort label", mutant_expression: "UsersController#likes" do
    def sort_label
      Nokogiri::HTML(response.body).at_css("#sort-dropdown-menu").text.squish
    end

    before { post login_authentication_path, params: { username_email: owner.username, password: "asa32A353#" } }

    { "most_likes" => "Sort by Most Likes", "unknown" => "Sort by Newest", ["most_likes"] => "Sort by Newest" }
      .each do |sort, label|
        it "names the sort applied for #{sort.inspect}" do
          get likes_user_path(owner.username), params: { sort: sort }

          expect(response).to have_http_status(:ok)
          expect(sort_label).to eq(label)
        end
      end

    it "names no sort when none is chosen" do
      get likes_user_path(owner.username)

      expect(sort_label).to eq("Sort by")
    end
  end
end
