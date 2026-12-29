# frozen_string_literal: true

require "rails_helper"

# A proposal's client information is for signed-in people: the list, its search and the proposal's JSON and page.
RSpec.describe "Project proposals: client information", type: :request,
  mutant_expression: ["ProjectProposalsController#index", "ProjectProposalsController#show",
                      "ProjectProposal.client_visible_to?", "ProjectProposal.searched_columns"] do
  include ContentSpecHelpers

  let(:member) { create(:user, :regular_user) }
  let!(:proposal) do
    create(:project_proposal, :approved, title: "Kite frame", client: "Zanzibar Widgets",
      client_type: "Organization / Organisation", username: "ann", description: "A frame for a kite")
  end

  def rows = Nokogiri::HTML(response.body).css("li > article")

  def row_details = rows.first.css(".border-top > div:first-child > span").map { |span| span.text.squish }

  def row_titles = rows.map { |row| row.at_css("h2").text.squish }

  def placeholder = Nokogiri::HTML(response.body).at_css("#SearchForm input[name='query']")["placeholder"]

  def search_for(query) = get(project_proposals_path, params: { query: })

  describe "a row of the list" do
    { "en" => ["By:", "Client: Zanzibar Widgets (Organization / Organisation)"],
      "fr" => ["Par :", "Client : Zanzibar Widgets (Organisation)"] }.each do |locale, (by, client)|
      it "names the author and the reviewer, and no client, for a guest in #{locale}" do
        get project_proposals_path(locale:)
        reviewer = "#{I18n.t('project_proposal.row.reviewed_by', locale:)} #{proposal.admin.username}".squish
        expect(row_details).to eq(["#{by} #{proposal.user.username}", reviewer])
        expect(response.body).not_to include("Zanzibar")
      end

      it "names the author and the client with its type for a member in #{locale}" do
        content_login!(member)
        get project_proposals_path(locale:)
        expect(row_details.first(2)).to eq(["#{by} #{proposal.user.username}", client])
      end
    end
  end

  describe "the search of the list" do
    ["Zanzibar", "zanzibar widgit"].each do |query|
      it "finds nothing for a guest by the client alone (#{query})" do
        search_for(query)
        expect(response).to have_http_status(:ok)
        expect(row_titles).to eq([])
      end

      it "finds the proposal for a member by the client (#{query})" do
        content_login!(member)
        search_for(query)
        expect(row_titles).to eq(["Kite frame"])
      end
    end

    it "still finds a proposal for a guest by its title" do
      search_for("Kite")
      expect(row_titles).to eq(["Kite frame"])
    end

    describe "between proposals made at the same moment" do
      before do
        moment = 1.day.ago
        create(:project_proposal, :approved, title: "By author", client: "Acme", username: "gizmo",
          description: "d", created_at: moment)
        create(:project_proposal, :approved, title: "By client", client: "Gizmo Corp", username: "bob",
          description: "a gizmo", created_at: moment)
      end

      it "ranks without the client for a guest" do
        search_for("gizmo")
        expect(row_titles).to eq(["By author", "By client"])
      end

      it "ranks a client match above an author match for a member" do
        content_login!(member)
        search_for("gizmo")
        expect(row_titles).to eq(["By client", "By author"])
      end
    end

    it "offers a guest a search by title or description, in English and French" do
      get project_proposals_path(locale: "en")
      expect(placeholder).to eq("Search proposals by title or description...")
      get project_proposals_path(locale: "fr")
      expect(placeholder).to eq("Rechercher par titre ou description...")
    end

    it "offers a member a search by client too, in English and French" do
      content_login!(member)
      get project_proposals_path(locale: "en")
      expect(placeholder).to eq("Search proposals by title, client, or description...")
      get project_proposals_path(locale: "fr")
      expect(placeholder).to eq("Rechercher par titre, client ou description...")
    end
  end

  describe "the proposal's JSON" do
    it "has no client type or client for a guest" do
      get project_proposal_path(proposal, format: :json)
      expect(response.parsed_body.keys).to include("title")
      expect(response.parsed_body.keys).not_to include("client_type", "client")
    end

    it "has the client type, and not the client, for a member" do
      content_login!(member)
      get project_proposal_path(proposal, format: :json)
      expect(response.parsed_body["client_type"]).to eq("Organization / Organisation")
      expect(response.parsed_body.keys).not_to include("client")
    end
  end

  describe "the proposal's page" do
    it "asks a guest to sign in instead of showing the client" do
      get project_proposal_path(proposal)
      expect(response.body).to include("to view client info.")
      expect(response.body).not_to include("Zanzibar")
    end

    it "shows a member the client" do
      content_login!(member)
      get project_proposal_path(proposal)
      expect(response.body).to include("Zanzibar Widgets")
      expect(response.body).not_to include("to view client info.")
    end
  end
end
