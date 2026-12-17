# frozen_string_literal: true

require "rails_helper"

# The React staff app's global search sends GET /staff_dashboard/search?query=...
# with Accept: application/json and an Authorization: Bearer token (no cookie session).
RSpec.describe "Staff dashboard search",
  type: :request,
  mutant_expression: ["StaffDashboardController*", "StaffDashboardController#search"] do
  let!(:space) { create(:space) }
  let(:staff) do
    create(:user, :staff, space: space, name: "Staff Member", username: "staffperson",
                          email: "staff.person@example.test")
  end
  let!(:target) do
    create(:user, :regular_user, name: "Zelda Findable", username: "zelda1", email: "zelda@example.test")
  end
  let(:bearer) { { "Authorization" => "Bearer #{staff.token}", "Accept" => "application/json" } }
  let(:keys) { %w[id name username email] }

  def expect_matching_users
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/json")
    expect(response.parsed_body.map { |u| u["id"] }).to eq([target.id])
    expect(response.parsed_body.first.keys).to match_array(keys)
  end

  it "sends the fields the staff app reads and no other user data" do
    target.update_columns(student_id: "300123456", flagged: true, wallet: 12)
    get "/staff_dashboard/search", params: { query: "Findable" }, headers: bearer
    user = response.parsed_body.first
    expect(user).to eq("id" => target.id, "name" => target.name, "username" => target.username, "email" => target.email)
    expect(response.body).not_to include("300123456")
  end

  it "sends the same fields when looking a user up by username" do
    get "/staff_dashboard/search", params: { username: target.username }, headers: bearer
    expect(response.parsed_body.map(&:keys)).to eq([keys])
  end

  it "answers the staff app's Bearer request (no .json suffix, Accept header)" do
    get "/staff_dashboard/search", params: { query: "Findable" }, headers: bearer
    expect_matching_users
  end

  it "answers the same through the .json suffix" do
    get "/staff_dashboard/search.json", params: { query: "Findable" }, headers: bearer
    expect_matching_users
  end

  it "answers a signed-in browser session asking for JSON" do
    log_in!(staff)
    get "/staff_dashboard/search.json", params: { query: "Findable" }
    expect_matching_users
  end

  it "answers {error: 'no params'} to a blank query over Bearer" do
    get "/staff_dashboard/search", params: { query: "" }, headers: bearer
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq("error" => "no params")
  end

  it "renders the HTML results page for a browser session" do
    log_in!(staff)
    get "/staff_dashboard/search", params: { query: "Findable" }
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Zelda Findable")
  end

  describe "who is found" do
    let(:other_space) { create(:space) }
    let!(:ada) do
      create(:user, :regular_user, name: "Ada Quillfeather", username: "quill1", email: "ada.q@example.test")
    end
    let!(:bob) do
      create(:user, :regular_user, name: "Bob Plain", username: "plainbob", email: "quillmail@example.test")
    end
    let!(:cy) { create(:user, :regular_user, name: "Cy Other", username: "quillcy", email: "cy@example.test") }
    let!(:dee) { create(:user, :regular_user, name: "Dee Else", username: "dee", email: "dee@example.test") }

    def found_usernames
      response.parsed_body.map { |user| user["username"] }
    end

    before do
      ada.update!(updated_at: 3.days.ago)
      bob.update!(updated_at: 1.day.ago)
      cy.update!(updated_at: 2.days.ago)
    end

    it "finds users by name, email or username, oldest update first" do
      get "/staff_dashboard/search", params: { query: "QUILL" }, headers: bearer
      expect(found_usernames).to eq(%w[quill1 quillcy plainbob])
    end

    it "finds nobody, and answers an empty list, when nothing matches" do
      get "/staff_dashboard/search", params: { query: "nomatchatall" }, headers: bearer
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end

    it "looks a username up exactly, not as part of other usernames, names or emails" do
      get "/staff_dashboard/search", params: { username: "quill" }, headers: bearer
      expect(response.parsed_body).to eq([])
      get "/staff_dashboard/search", params: { username: "quill1" }, headers: bearer
      expect(found_usernames).to eq(["quill1"])
    end

    it "prefers the username over the query when both are sent" do
      get "/staff_dashboard/search", params: { username: "dee", query: "quill" }, headers: bearer
      expect(found_usernames).to eq(["dee"])
    end

    it "searches by query when the username is blank" do
      get "/staff_dashboard/search", params: { username: "", query: "quillcy" }, headers: bearer
      expect(found_usernames).to eq(["quillcy"])
    end

    it "does not take a query as a username" do
      get "/staff_dashboard/search", params: { query: "dee" }, headers: bearer
      expect(found_usernames).to eq(["dee"])
      get "/staff_dashboard/search", params: { username: "", query: "" }, headers: bearer
      expect(response.parsed_body).to eq("error" => "no params")
    end
  end

  describe "a search with nothing to look for" do
    it "answers the staff app with an error object when no parameter is sent" do
      get "/staff_dashboard/search", headers: bearer
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("error" => "no params")
    end

    it "answers the same to blank text and a blank username" do
      get "/staff_dashboard/search", params: { query: "   ", username: "" }, headers: bearer
      expect(response.parsed_body).to eq("error" => "no params")
    end

    it "sends a browser back to the dashboard with an alert" do
      log_in!(staff)
      get "/staff_dashboard/search"
      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:alert]).to eq("No search parameters.")
    end

    it "sends a browser with only a blank username back to the dashboard" do
      log_in!(staff)
      get "/staff_dashboard/search", params: { username: "" }
      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:alert]).to eq("No search parameters.")
    end
  end

  describe "the results page" do
    let!(:cardless) do
      create(:user, :regular_user, name: "Cardless Searchable", username: "cardless1", email: "cardless@example.test")
    end
    let!(:carded) do
      create(:user, :regular_user, name: "Carded Searchable", username: "carded1", email: "carded@example.test")
    end
    let!(:reader) { create(:pi_reader, space: space) }

    before do
      create(:rfid, user: carded)
      create(:rfid, user: nil, mac_address: reader.pi_mac_address, card_number: "LOOSE0000001")
      log_in!(staff)
    end

    it "lists every match with its email and no other user" do
      get "/staff_dashboard/search", params: { query: "Searchable" }
      expect(response.body).to include("Cardless Searchable", "cardless@example.test")
      expect(response.body).to include("Carded Searchable", "carded@example.test")
      expect(response.body).not_to include(target.email)
    end

    it "says so when nobody matches" do
      get "/staff_dashboard/search", params: { query: "nomatchatall" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("No results")
      expect(response.body).not_to include("Searchable")
    end

    it "looks one user up by username" do
      get "/staff_dashboard/search", params: { username: "carded1" }
      expect(response.body).to include("Carded Searchable")
      expect(response.body).not_to include("Cardless Searchable")
    end

    it "offers the unlinked cards only to a user without a card" do
      get "/staff_dashboard/search", params: { query: "Searchable" }
      expect(response.body).to include("unlinked_card_menu_#{cardless.id}", "Tapped at #{space.name}")
      expect(response.body).not_to include("unlinked_card_menu_#{carded.id}")
    end

    it "offers no unlinked cards when every match has a card" do
      get "/staff_dashboard/search", params: { username: "carded1" }
      expect(response.body).not_to include("unlinked_card_menu_", "Tapped at")
    end
  end
end
