# frozen_string_literal: true

require "rails_helper"

# The recent sessions table on an admin user's page names the room of the reader each session was signed in at.
# The readers of all shown sessions are looked up together, so the number of reader queries does not grow with the
# number of sessions.
RSpec.describe "Admin user page session locations", type: :request, mutant_expression: "Admin::UsersController*" do
  let(:admin) { create(:user, :admin) }
  let(:target) { create(:user, :regular_user) }
  let(:space) { create(:space) }
  let(:now) { whole_second_now }

  before do
    travel_to(now)
    block_external_http!
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
  end

  after { travel_back }

  def session_at(minutes_ago, mac:, ended: true)
    sign_in = now - minutes_ago.minutes
    create(:lab_session, user: target, space: space, mac_address: mac, sign_in_time: sign_in,
           sign_out_time: ended ? sign_in + 5.minutes : now + 1.hour)
  end

  def create_reader(mac, location)
    create(:pi_reader, space: space, pi_mac_address: mac, pi_location: location)
  end

  # The location cell of each shown session, newest first.
  def locations
    Capybara.string(response.body).all("table.admin-table tr").map { |row| row.all("td")[3].text.strip }
  end

  it "shows the reader's room for active and finished sessions, and nothing for an unknown or missing reader" do
    create_reader("aa:bb:cc:dd:ee:01", "Makerspace Front")
    create_reader("aa:bb:cc:dd:ee:02", "Electronics Lab")
    session_at(10, mac: "aa:bb:cc:dd:ee:01", ended: false)
    session_at(20, mac: "aa:bb:cc:dd:ee:02")
    session_at(30, mac: "aa:bb:cc:dd:ee:99")
    session_at(40, mac: nil)
    session_at(50, mac: "")

    get admin_user_path(target)

    expect(locations).to eq(["Makerspace Front", "Electronics Lab", "", "", ""])
  end

  it "matches the session's address to the reader's regardless of case, dashes and surrounding spaces" do
    create_reader("AA:BB:CC:DD:EE:03", "Legacy Upper Case")
    create_reader("aa:bb:cc:dd:ee:04", "Lower Case")
    session_at(10, mac: "aa-bb-cc-dd-ee-03")
    session_at(20, mac: " AA-BB-CC-DD-EE-04 ")

    get admin_user_path(target)

    expect(locations).to eq(["Legacy Upper Case", "Lower Case"])
  end

  it "shows the same reader's room for several sessions" do
    create_reader("aa:bb:cc:dd:ee:05", "Shared Reader")
    session_at(10, mac: "aa:bb:cc:dd:ee:05")
    session_at(20, mac: "AA:BB:CC:DD:EE:05")

    get admin_user_path(target)

    expect(locations).to eq(["Shared Reader", "Shared Reader"])
  end

  it "looks the readers up in one query however many sessions are shown" do
    create_reader("aa:bb:cc:dd:ee:06", "Counted Reader")
    reader_queries = -> { capture_queries { get admin_user_path(target) }.grep(/FROM "pi_readers"/).size }
    session_at(1, mac: "aa:bb:cc:dd:ee:06")
    get admin_user_path(target)
    one = reader_queries.call
    5.times do |i|
      session_at(10 + i, mac: "aa:bb:cc:dd:ee:9#{i}")
      create_reader("aa:bb:cc:dd:ee:9#{i}", "Reader #{i}") if i.even?
    end

    expect(reader_queries.call).to eq(one)
    expect(one).to eq(1)
  end
end
