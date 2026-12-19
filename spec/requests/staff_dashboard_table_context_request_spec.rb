# frozen_string_literal: true

require "rails_helper"

# What the dashboard tables read from the controller: the newest sign-ups. The certifications shown for each
# signed-in user are pinned in staff_dashboard_certifications_column_request_spec.rb.
RSpec.describe "Staff dashboard table context",
  type: :request,
  mutant_expression: ["StaffDashboardController*", "StaffDashboardController#load_table_context"] do
  include StaffDashboardSpecHelpers

  let!(:space) { create(:space, name: "Table Lab") }
  let!(:staff) { sign_in_as(:staff, space: space) }

  def page
    Nokogiri::HTML(response.body)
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
end
