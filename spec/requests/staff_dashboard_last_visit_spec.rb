# frozen_string_literal: true

require "rails_helper"

# The staff dashboard tables say when and where a user was last seen. "Latest session" is
# the user's newest session (highest id) in any space, however the database returns the
# rows, and every table must name it from the same full set of the user's sessions.
RSpec.describe "Staff dashboard last visit cells",
  type: :request,
  mutant_expression: [
    "StaffDashboardController*",
    "StaffDashboardController#index",
    "StaffDashboardController#search",
  ] do
  include StaffDashboardSpecHelpers

  let!(:space) { create(:space, name: "Here Lab") }
  let!(:elsewhere) { create(:space, name: "Elsewhere Lab") }
  let!(:staff) { sign_in_as(:staff, space: space) }
  let(:visitor) { create(:user, :regular_user, name: "Mixed Visitor", username: "mixedvisitor") }

  # An older session in another space that is rewritten after the newer ones, so the
  # database returns it last. The space column is indexed, so changing it moves the row
  # to the end of both the table and the user_id index (a plain update can leave an index
  # scan in id order).
  def rewrite_older_session
    older = create(:lab_session, user: visitor, space: space, sign_in_time: 6.hours.ago, sign_out_time: 5.hours.ago)
    yield
    older.update!(space: elsewhere)
  end

  def cell_texts(html, selector)
    Nokogiri::HTML(html).css(selector).map { |cell| cell.text.squish }
  end

  # The cells of the person's row in one of the two lower tables, which the search page shares with the dashboard.
  def row_cells(table) = cell_texts(response.body, "#{table} tr[data-user-id='#{visitor.id}'] td")

  context "when the user is signed in here and has an older visit elsewhere" do
    before do
      rewrite_older_session do
        create(:lab_session, user: visitor, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      end
    end

    it "names the latest session's space in the dashboard index rows" do
      get "/staff_dashboard"

      expect(response).to have_http_status(:ok)
      cells = cell_texts(response.body, "tr[data-user-id='#{visitor.id}'] td.align-middle")
      expect(cells).to include("about 5 hours ago at Elsewhere Lab")
    end

    it "names the latest session's space in the search signed-in table" do
      get "/staff_dashboard/search", params: { username: visitor.username }

      expect(response).to have_http_status(:ok)
      expect(row_cells("#signed-in-table")).to include("about 5 hours ago at Elsewhere Lab")
    end
  end

  context "when the user has three visits in different spaces" do
    before do
      create(:lab_session, user: visitor, space: elsewhere, sign_in_time: 9.hours.ago, sign_out_time: 8.hours.ago)
      create(:lab_session, user: visitor, space: space, sign_in_time: 6.hours.ago, sign_out_time: 5.hours.ago)
      create(:lab_session, user: visitor, space: elsewhere, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    end

    it "shows the end and the space of the second newest visit, not the newest one's" do
      get "/staff_dashboard/search", params: { username: visitor.username }

      expect(cell_texts(response.body, "td.signed_in-cell")).to eq(["about 2 hours ago at Elsewhere Lab"])
      expect(row_cells("#signed-out-users")).to include("about 5 hours ago at Here Lab")
    end
  end

  context "when the user has left and the latest session is the one in this space" do
    before do
      rewrite_older_session do
        create(:lab_session, user: visitor, space: space, sign_in_time: 2.hours.ago, sign_out_time: 1.hour.ago)
      end
    end

    it "names the latest session's space in the search result's last seen cell" do
      get "/staff_dashboard/search", params: { username: visitor.username }

      expect(cell_texts(response.body, "td.signed_in-cell")).to eq(["about 1 hour ago at Here Lab"])
    end
  end

  context "when the user signed out of this space" do
    before do
      rewrite_older_session do
        create(:lab_session, user: visitor, space: space, sign_in_time: 4.hours.ago, sign_out_time: 3.hours.ago)
        create(:lab_session, user: visitor, space: elsewhere, sign_in_time: 2.hours.ago, sign_out_time: 1.hour.ago)
      end
    end

    it "shows the last visit to this space in the signed-out table" do
      get "/staff_dashboard/search", params: { username: visitor.username }

      expect(row_cells("#signed-out-users")).to include("about 3 hours ago at Here Lab")
    end
  end

  # The signed in state and the sign in or out button follow the newest session (highest id), the
  # same session the last seen cell names, not the session that ends last.
  describe "signed in state of a user whose newest session is not the one that ends last" do
    def button_classes(html, selector)
      Nokogiri::HTML(html).css(selector).flat_map { |button| button["class"].to_s.split }
    end

    def signup_button_classes
      button_classes(response.body, "#newly-signed-up tr:has(a[href$='#{visitor.username}']) button")
    end

    def create_visits(newest_ends_in_future:)
      create(:lab_session, user: visitor, space: space, sign_in_time: 3.hours.ago, sign_out_time: 2.hours.from_now)
      newest_out = newest_ends_in_future ? 3.hours.from_now : 1.hour.ago
      create(:lab_session, user: visitor, space: elsewhere, sign_in_time: 2.hours.ago, sign_out_time: newest_out)
    end

    context "when the newest session has ended but an older one is still running here" do
      before { create_visits(newest_ends_in_future: false) }

      it "shows the search result as signed out with a sign in button" do
        get "/staff_dashboard/search", params: { username: visitor.username }

        expect(cell_texts(response.body, "td.status-cell")).to eq([I18n.t("staff_dashboard.search.signed_out")])
        expect(button_classes(response.body, "td.action-cell button")).to include("check-button")
      end

      it "offers the new sign-up row a sign in button" do
        get "/staff_dashboard"

        expect(signup_button_classes).to include("check-button")
      end
    end

    context "when the newest session is still running elsewhere and an older one ended here" do
      before do
        create(:lab_session, user: visitor, space: space, sign_in_time: 3.hours.ago, sign_out_time: 2.hours.ago)
        create(:lab_session, user: visitor, space: elsewhere, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      end

      it "shows the search result as signed in with a sign out button" do
        get "/staff_dashboard/search", params: { username: visitor.username }

        expect(cell_texts(response.body, "td.status-cell")).to eq([I18n.t("staff_dashboard.search.signed_in")])
        expect(button_classes(response.body, "td.action-cell button")).to include("x-button")
      end

      it "offers the new sign-up row a sign in button: the newest session is elsewhere" do
        get "/staff_dashboard"

        expect(signup_button_classes).to include("check-button")
      end
    end

    context "when the newest session is the one running here" do
      before { create(:lab_session, user: visitor, space: space, sign_in_time: 1.day.ago, sign_out_time: 1.day.since) }

      it "shows signed in and a sign out button in the search and the new sign-up row" do
        get "/staff_dashboard/search", params: { username: visitor.username }
        expect(button_classes(response.body, "td.action-cell button")).to include("x-button")

        get "/staff_dashboard"
        expect(signup_button_classes).to include("x-button")
      end
    end

    context "when the user has no sessions" do
      it "shows signed out with a sign in button" do
        get "/staff_dashboard/search", params: { username: visitor.username }

        expect(cell_texts(response.body, "td.status-cell")).to eq([I18n.t("staff_dashboard.search.signed_out")])
        expect(button_classes(response.body, "td.action-cell button")).to include("check-button")
      end
    end
  end

  describe "refresh_tables", mutant_expression: "StaffDashboardController#refresh_tables" do
    before do
      rewrite_older_session do
        create(:lab_session, user: visitor, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      end
    end

    it "names the latest session's space in the signed-in table" do
      get "/staff_dashboard/refresh_tables"

      expect(cell_texts(json["signed_in"], "td.sign_out_time-cell")).to include("about 5 hours ago at Elsewhere Lab")
    end

    it "checks the walk-in sheet of every signed-in row in a space that needs one" do
      mtc = create(:space, name: "MTC")
      signed = create(:user, :regular_user, name: "Signed Visitor")
      unsigned = create(:user, :regular_user, name: "Unsigned Visitor")
      create(:walk_in_safety_sheet, :is_adult, user: signed, space: mtc)
      [signed, unsigned, visitor].each do |user|
        create(:lab_session, user: user, space: mtc, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      end
      sign_in_as(:staff, space: mtc)

      get "/staff_dashboard/refresh_tables"
      rows = Nokogiri::HTML(json["signed_in"]).css("tr[data-user-id]")

      expect(rows.size).to eq(3)
      expect(rows.count { |row| row.text.include?("Did not sign sheet") }).to eq(2)
      get "/staff_dashboard"
      expect(response.body.scan("Did not sign sheet").size).to eq(2)
    end
  end
end
