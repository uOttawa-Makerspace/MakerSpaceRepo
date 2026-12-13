# frozen_string_literal: true

require "rails_helper"

# What the dashboard tables read from the controller: the newest sign-ups and the certifications shown for each
# signed-in user (only those for trainings given in the room, except in the CEED room, which shows all).
RSpec.describe "Staff dashboard table context",
  type: :request,
  mutant_expression: ["StaffDashboardController*", "StaffDashboardController#load_table_context"] do
  include StaffDashboardSpecHelpers

  let!(:space) { create(:space, name: "Table Lab") }
  let!(:staff) { sign_in_as(:staff, space: space) }

  def page
    Nokogiri::HTML(response.body)
  end

  def certify(user, training, in_space)
    session = create(:training_session, training: training, space: in_space)
    create(:certification, user: user, training: training, training_session: session)
  end

  describe "newly signed up table" do
    it "lists the ten newest users, newest first" do
      create_list(:user, 12, :regular_user)

      get staff_dashboard_index_path

      listed = page.css("tbody#newly-signed-up tr.add-rows .add-username-cell a").map { |link| link["href"] }
      expect(listed).to eq(User.order(id: :desc).limit(10).map { |user| user_path(user.username) })
    end

    it "offers sign out for a user signed in here and sign in for one who is not" do
      here = create(:user, :regular_user)
      away = create(:user, :regular_user)
      sign_in_session(here, space)

      get staff_dashboard_index_path

      rows = page.css("tbody#newly-signed-up tr.add-rows").to_h { |row| [row.at_css(".add-username-cell a")["href"], row] }
      expect(rows[user_path(here.username)].at_css("button[aria-label='Sign out']")).to be_present
      expect(rows[user_path(away.username)].at_css("button[aria-label='Sign in']")).to be_present
    end
  end

  describe "certifications in the refreshed signed-in table" do
    let(:visitor) { create(:user, :regular_user) }
    let(:given_here) { create(:training, name_en: "Given Here", spaces: [space]) }
    let(:given_elsewhere) { create(:training, name_en: "Given Elsewhere", spaces: [create(:space)]) }

    def refreshed_certification_names
      get "/staff_dashboard/refresh_tables"
      Nokogiri::HTML(json["signed_in"]).css("td.certifications-cell .cert-holder").map { |holder| holder.children.first.text.squish }
    end

    before do
      sign_in_session(visitor, space)
      certify(visitor, given_here, space)
      certify(visitor, given_elsewhere, space)
    end

    it "shows only the certifications for trainings given in the room" do
      expect(refreshed_certification_names).to eq(["Given Here"])
    end

    it "shows a certification for a training given in another room in the CEED room" do
      ceed = create(:space, name: "CEED")
      sign_in_as(:staff, space: ceed)
      newcomer = create(:user, :regular_user)
      sign_in_session(newcomer, ceed)
      certify(newcomer, given_elsewhere, ceed)

      expect(refreshed_certification_names).to eq(["Given Elsewhere"])
    end
  end
end
