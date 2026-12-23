# frozen_string_literal: true

require "rails_helper"

# The "visits in the past two months" number of a signed-in row: the user's visits to this space
# created in the two calendar months up to now, both ends included. Every response that lists the
# signed-in users shows the same number: the page, the refresh_tables JSON, the live broadcast and
# the search page.
RSpec.describe "Staff dashboard visits column", type: :request do
  include StaffDashboardSpecHelpers
  include ActiveSupport::Testing::TimeHelpers
  include_context "with test cable adapter"

  around { |example| travel_to(Time.zone.local(2027, 3, 12, 12)) { example.run } }

  let!(:space) { create(:space, name: "MTC") }
  let!(:staff) { sign_in_as(:staff, space: space) }
  let(:regular) { create(:user, :regular_user) }
  let(:newcomer) { create(:user, :regular_user) }

  # A visit that is over, recorded at the given time.
  def visit(user, at, where: space)
    create(:lab_session, user: user, space: where, created_at: at, sign_in_time: at, sign_out_time: at + 1.hour)
  end

  # The running visit that puts the user on the table.
  def running_visit(user, at)
    create(:lab_session, user: user, space: space, created_at: at, sign_in_time: at, sign_out_time: 2.hours.from_now)
  end

  before do
    running_visit(regular, Time.current)
    visit(regular, 2.months.ago)
    visit(regular, 2.months.ago - 1.second)
    visit(regular, 1.month.ago)
    visit(regular, 1.day.from_now)
    visit(regular, 1.week.ago, where: create(:space))
    # signed in since before the two months began, with no other visit
    running_visit(newcomer, 3.months.ago)
  end

  # The visits cell is the third from the end of a signed-in row, on every table.
  def shown_visits(html, user)
    Nokogiri::HTML(html).at_css("tr[data-user-id='#{user.id}']").css("> td")[-3].text.strip
  end

  def check_rows(html)
    expect(shown_visits(html, regular)).to eq("3") # now, two months ago to the second and one month ago
    expect(shown_visits(html, newcomer)).to eq("0")
  end

  it "shows it on the dashboard page" do
    get staff_dashboard_index_path

    expect(response).to have_http_status(:ok)
    check_rows(response.body)
  end

  it "shows it in the refresh_tables JSON" do
    get "/staff_dashboard/refresh_tables"

    check_rows(json["signed_in"])
  end

  it "shows it in the live table broadcast" do
    rows = have_broadcasted_to(StaffDashboardChannel.table_stream(space.id, :en)).from_channel(Turbo::StreamsChannel)
    shown = rows.with { |html| check_rows(html) }

    expect { StaffDashboardChannel.broadcast_table_updates(space.id) }.to shown
  end

  it "shows it on the search page" do
    get staff_dashboard_search_path, params: { query: regular.name }

    expect(response).to have_http_status(:ok)
    cells = Nokogiri::HTML(response.body).css("tr").filter_map do |row|
      row.css("> td")[-3]&.text&.strip if row.at_css("button.x-button") && row.text.include?(regular.email)
    end
    expect(cells).to include("3")
  end
end
