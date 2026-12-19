# frozen_string_literal: true

require "rails_helper"

# Who may use the staff dashboard's writes and JSON reads: staff and admins only. A guest is sent to
# the login page, anyone else (a regular member, a Volunteer Program member) to the home page.
RSpec.describe "Staff dashboard roles",
  type: :request,
  mutant_expression: [
    "StaffDashboardController*",
    "StaffDashboardController#add_signed_in_users_to_teams",
    "StaffDashboardController#change_space",
    "StaffDashboardController#index",
    "StaffDashboardController#search",
    "StaffDashboardController#populate_users"
  ] do
  let!(:space) { create(:space, name: "JMTS") }
  let!(:other_space) { create(:space, name: "Other") }
  let!(:visitor) { create(:user, :regular_user, name: "Findable Visitor", email: "findable.visitor@example.com") }

  before do
    create(:lab_session, space: space, user: visitor, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
  end

  # A regular member who has joined the Volunteer Program.
  def sign_in_volunteer(**attrs)
    user = create(:user, :regular_user, **attrs)
    create(:program, :volunteer_program, user: user)
    expect(user).to be_volunteer
    log_in!(user)
    user
  end

  def sign_in_member(role, **attrs)
    role == :volunteer ? sign_in_volunteer(**attrs) : sign_in_as(role, **attrs)
  end

  def expect_login_redirect
    expect(response).to have_http_status(:found)
    expect(response.location).to start_with("http://www.example.com/login")
  end

  def expect_root_redirect
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq("You don't have access to that page.")
  end

  # A guest is sent to sign in; a signed-in user who is not staff goes home from a page and gets 403 over JSON.
  def expect_refused(role, json: false)
    return expect_login_redirect if role == :guest

    json ? expect(response).to(have_http_status(:forbidden)) : expect_root_redirect
  end

  describe "PATCH add_signed_in_users_to_teams" do
    %i[guest regular volunteer].each do |role|
      it "refuses a #{role} and adds nobody to the Teams Program" do
        sign_in_member(role, space: space)

        expect { patch staff_dashboard_add_signed_in_users_to_teams_path }
          .not_to(change { [Program.count, Program.where(program_type: Program::TEAMS).count] })

        expect_refused(role)
        expect(visitor.programs.where(program_type: Program::TEAMS)).to be_empty
      end
    end

    it "lets an admin add the signed-in users to the Teams Program" do
      sign_in_as(:admin, space: space)

      expect { patch staff_dashboard_add_signed_in_users_to_teams_path }.to change(Program, :count).by(1)

      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(visitor.programs.pluck(:program_type)).to eq([Program::TEAMS])
    end
  end

  describe "PUT change_space" do
    %i[guest regular volunteer].each do |role|
      it "refuses a #{role} over JSON and leaves their space alone" do
        user = sign_in_member(role, space: space)

        put staff_dashboard_change_space_path, params: { space_id: other_space.id }, as: :json

        expect_refused(role, json: true)
        expect(response.body).not_to include('"status":"ok"')
        expect(user.reload.space_id).to eq(space.id) if user
      end

      it "refuses a #{role} over HTML and leaves their space alone" do
        user = sign_in_member(role, space: space)

        put staff_dashboard_change_space_path, params: { space_id: other_space.id }

        expect_refused(role)
        expect(user.reload.space_id).to eq(space.id) if user
      end
    end
  end

  describe "the JSON reads" do
    let(:reads) do
      {
        index: -> { get "/staff_dashboard.json" },
        search: -> { get "/staff_dashboard/search.json", params: { query: "Findable" } },
        populate_users: -> { get staff_dashboard_populate_users_path(format: :json), params: { search: "Findable" } }
      }
    end

    %i[guest regular volunteer].each do |role|
      it "refuses a #{role} on every read without sending user data" do
        sign_in_member(role, space: space)

        reads.each_value do |read|
          instance_exec(&read)

          expect_refused(role, json: true)
          expect(response.body).not_to include(visitor.email, visitor.username, visitor.name)
        end
      end
    end

    it "answers staff and admins with the signed-in user" do
      %i[staff admin].each do |role|
        sign_in_as(role, space: space)

        get "/staff_dashboard.json"
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body["space_users"].map { |u| u["id"] }).to eq([visitor.id])

        get "/staff_dashboard/search.json", params: { query: "Findable" }
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.map { |u| u["id"] }).to eq([visitor.id])

        get staff_dashboard_populate_users_path(format: :json), params: { search: "Findable" }
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body["users"].map { |u| u["username"] }).to eq([visitor.username])
      end
    end
  end
end
