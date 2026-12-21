# frozen_string_literal: true

require "rails_helper"

# The project proposals a repository can be linked to: the new and edit forms list the approved
# ones by title, and the show page's link form lists them by semester with the semester label.
RSpec.describe "Repository project proposal choices", type: :request, mutant_expression: "RepositoriesController*" do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, title: "Laser Lamp", users: [owner]) }
  # Created in an order that is neither by title nor by semester, so each listing shows its own sort.
  let!(:alpha) { create(:project_proposal, :approved, title: "Alpha Proposal", season: :fall, year: 2024) }
  let!(:zeta) { create(:project_proposal, :approved, title: "Zeta Proposal", season: :winter, year: 2026) }
  let!(:middle) { create(:project_proposal, :approved, title: "Middle Proposal", season: :summer, year: 2025) }

  before do
    create(:project_proposal, :not_approved, title: "Beta Pending")
    content_login!(owner)
  end

  def form_choices
    select = Nokogiri::HTML(response.body).at_css("select[name='repository[project_proposal_id]']")
    select.css("option").map { |option| [option.text, option["value"]] }
  end

  let(:approved_by_title) do
    [["No project linked", ""],
     ["Alpha Proposal", alpha.id.to_s],
     ["Middle Proposal", middle.id.to_s],
     ["Zeta Proposal", zeta.id.to_s]]
  end

  describe "the new form", mutant_expression: "RepositoriesController#new" do
    it "lists the approved proposals by title, valued by id" do
      get new_repository_path(owner.username)
      expect(form_choices).to eq(approved_by_title)
    end
  end

  describe "the new form refused on create", mutant_expression: "RepositoriesController#create" do
    it "lists the approved proposals by title again" do
      post repositories_path(owner.username), params: { repository: { title: "", share_type: "public" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(form_choices).to eq(approved_by_title)
    end
  end

  describe "the edit form", mutant_expression: "RepositoriesController#edit" do
    it "lists the approved proposals by title, valued by id" do
      get edit_repository_path(owner.username, repo.slug)
      expect(form_choices).to eq(approved_by_title)
    end
  end

  describe "the edit form refused on update", mutant_expression: "RepositoriesController#update" do
    def refused_update
      patch repository_path(owner.username, repo.slug), params: { repository: { title: "", share_type: "public" } }
    end

    it "lists the approved proposals by title again" do
      refused_update
      expect(response).to have_http_status(:unprocessable_content)
      expect(form_choices).to eq(approved_by_title)
    end

    it "shows the refusal on the form only, not on the next page" do
      refused_update
      expect(flash[:alert]).to be_present
      get repository_path(owner.username, repo.slug)
      expect(flash[:alert]).to be_nil
    end
  end

  describe "the show page's link form", mutant_expression: "RepositoriesController#show" do
    it "lists the approved proposals newest semester first, each with its semester label" do
      get repository_path(owner.username, repo.slug)
      select = Nokogiri::HTML(response.body).at_css("select#search_project_proposals")
      choices = select.css("option").drop(1).map { |option| [option.text, option["value"], option["data-semester"]] }
      expect(choices).to eq([
                              ["Zeta Proposal", zeta.id.to_s, "Winter 2026"],
                              ["Middle Proposal", middle.id.to_s, "Summer 2025"],
                              ["Alpha Proposal", alpha.id.to_s, "Fall 2024"]
                            ])
    end
  end
end
