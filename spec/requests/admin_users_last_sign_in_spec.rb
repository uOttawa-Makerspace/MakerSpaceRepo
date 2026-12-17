# frozen_string_literal: true

require "rails_helper"

# The "Last sign in" column of the admin user list, its search and the signed-in tab: the newest sign in time
# of the user's visits (the value the sort uses), "-" when the user never signed in.
RSpec.describe "Admin users last sign in column", type: :request, mutant_expression: "Admin::UsersController*" do
  let(:admin) { create(:user, :admin) }
  let(:space) { create(:space) }
  let(:now) { Time.zone.now.change(usec: 0) }

  let!(:never) { create(:user, :regular_user, username: "lsnever", name: "Ls Never") }
  let!(:ordered) { create(:user, :regular_user, username: "lsordered", name: "Ls Ordered") }
  let!(:backfilled) { create(:user, :regular_user, username: "lsbackfilled", name: "Ls Backfilled") }
  let!(:other) { create(:user, :regular_user, username: "lsother", name: "Ls Other") }

  before do
    travel_to(now)
    block_external_http!
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
    visit_at(ordered, 10.days.ago)
    visit_at(ordered, 2.days.ago)
    visit_at(other, 40.days.ago)
    # the newest visit by time is the one with the lowest id
    visit_at(backfilled, 3.days.ago)
    visit_at(backfilled, 20.days.ago)
  end

  after { travel_back }

  def visit_at(user, time)
    create(:lab_session, user: user, space: space, sign_in_time: time, sign_out_time: time + 1.hour)
  end

  def page = Capybara.string(response.body)

  def row_for(username) = page.find("tr", text: username)

  # The "Last sign in" cell of the user's row, found through its column header ("Signed in").
  def last_sign_in_cell(username)
    column = page.all("th").index { |header| header.text.strip.start_with?("Signed in") }
    row_for(username).all("td")[column].text.strip
  end

  # The usernames of the listed rows, top to bottom.
  def listed_usernames
    page.all("table.admin-table tr td:first-child").map { |cell| cell.text.strip.split.first }
  end

  shared_examples "the last sign in column" do
    it "shows the newest sign in time of the visits, and a dash without visits" do
      expect(response).to have_http_status(:ok)
      expect(last_sign_in_cell("lsordered")).to include("2 days")
      expect(last_sign_in_cell("lsother")).to include("about 1 month")
      expect(last_sign_in_cell("lsnever")).to eq("-")
    end

    it "shows the newest time for a user whose newest visit was recorded first" do
      expect(last_sign_in_cell("lsbackfilled")).to include("3 days")
    end
  end

  describe "GET /admin/users" do
    before { get admin_users_path }

    it_behaves_like "the last sign in column"
  end

  describe "GET /admin/users/search" do
    before { get search_admin_users_path(q: "Ls ") }

    it_behaves_like "the last sign in column"
  end

  it "sorts the list by the same time it shows" do
    get admin_users_path(sort: "lab_sessions.sign_in_time", direction: "desc")
    expected = %w[lsordered lsbackfilled lsother lsnever]
    expect(listed_usernames & expected).to eq(expected)
  end

  it "shows the newest sign in time in the signed-in tab" do
    create(:lab_session, user: backfilled, space: space, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.from_now)
    get admin_users_path(p: "signed_in_users")
    expect(response).to have_http_status(:ok)
    expect(last_sign_in_cell("lsbackfilled")).to include("1 hour")
  end

  it "lists a deleted account with an open visit in the signed-in tab, marked as deleted" do
    gone = create(:user, :regular_user, username: "lsgone", name: "Ls Gone", deleted: true)
    create(:lab_session, user: gone, space: space, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.from_now)
    get admin_users_path(p: "signed_in_users")
    expect(response).to have_http_status(:ok)
    expect(row_for("lsgone").text).to include("Deleted")
    expect(last_sign_in_cell("lsgone")).to include("1 hour")
  end
end
