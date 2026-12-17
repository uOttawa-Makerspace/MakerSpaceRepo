# frozen_string_literal: true

require "rails_helper"

# A visit is still running only while its sign out time is after now; a visit that ends at exactly
# now is over. Every place that asks the question must agree, at the boundary too.
RSpec.describe "A visit that is still running", type: :request do
  include StaffDashboardSpecHelpers

  let!(:space) { create(:space, name: "Here Lab") }
  let!(:elsewhere) { create(:space, name: "Elsewhere Lab") }
  let(:now) { Time.zone.now.change(usec: 0) }
  let(:running) { create(:user, :regular_user, name: "Running Visitor", username: "runningvisitor") }
  let(:ending) { create(:user, :regular_user, name: "Ending Visitor", username: "endingvisitor") }
  let(:away) { create(:user, :regular_user, name: "Away Visitor", username: "awayvisitor") }

  before do
    travel_to(now)
    create(:lab_session, user: running, space: space, sign_in_time: now - 1.hour, sign_out_time: now + 1.second)
    create(:lab_session, user: ending, space: space, sign_in_time: now - 1.hour, sign_out_time: now)
    create(:lab_session, user: away, space: elsewhere, sign_in_time: now - 1.hour, sign_out_time: now + 1.hour)
  end

  after { travel_back }

  def page = Capybara.string(response.body)

  describe "Space rosters" do
    it "lists only the running visit as signed in; a visit ending exactly now is in neither roster" do
      expect(space.signed_in_users).to eq([running])
      expect(space.recently_signed_out_users).to be_empty
    end

    it "lists a visit that ended before now as recently signed out, unless the user has a running visit" do
      past = create(:user, :regular_user)
      create(:lab_session, user: past, space: space, sign_in_time: now - 3.hours, sign_out_time: now - 1.second)
      create(:lab_session, user: running, space: space, sign_in_time: now - 3.hours, sign_out_time: now - 2.hours)
      expect(space.recently_signed_out_users).to eq([past])
    end
  end

  describe "Staff dashboard search" do
    before { sign_in_as(:staff, space: space) }

    def status_of(user) = page.find("tr.sign-in-or-out", text: user.name).find("td.status-cell").text.squish

    it "shows a running visit as signed in and one ending now as signed out" do
      get "/staff_dashboard/search", params: { username: running.username }
      expect(status_of(running)).to eq(I18n.t("staff_dashboard.search.signed_in"))
      get "/staff_dashboard/search", params: { username: ending.username }
      expect(status_of(ending)).to eq(I18n.t("staff_dashboard.search.signed_out"))
    end
  end

  describe "Staff dashboard new sign-ups" do
    before { sign_in_as(:staff, space: space) }

    def button_for(user)
      row = page.find("#newly-signed-up tr", text: user.name)
      row.has_css?("button.x-button") ? :sign_out : :sign_in
    end

    it "offers sign out for a running visit here, and sign in otherwise" do
      get "/staff_dashboard"
      expect(button_for(running)).to eq(:sign_out)
      expect(button_for(ending)).to eq(:sign_in)
      expect(button_for(away)).to eq(:sign_in)
    end
  end

  describe "Admin user page and signed-in list" do
    let(:admin) { create(:user, :admin) }

    before { log_in!(admin) }

    it "shows the running visit as current and the one ending now as over" do
      get admin_user_path(running)
      expect(page).to have_css("tr.current-session")
      expect(page).to have_css(".status-online")
      get admin_user_path(ending)
      expect(page).to have_no_css("tr.current-session")
      expect(page).to have_no_css(".status-online")
      expect(page).to have_no_text(I18n.t("admin_area.users.show.in_lab"))
    end

    it "lists only running visits in the signed-in tab" do
      get admin_users_path(p: "signed_in_users")
      expect(page).to have_text(running.username)
      expect(page).to have_text(away.username)
      expect(page).to have_no_text(ending.username)
    end
  end
end
