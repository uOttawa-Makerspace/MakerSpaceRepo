# frozen_string_literal: true

require "rails_helper"

# The signed-out rows say when each person left this space: in the refresh_tables JSON, on the dashboard page and
# in the live broadcast.
RSpec.describe "Staff dashboard signed-out rows", type: :request do
  include StaffDashboardSpecHelpers
  include ActiveSupport::Testing::TimeHelpers
  include_context "with test cable adapter"

  around { |example| travel_to(Time.zone.local(2027, 3, 12, 12)) { example.run } }

  let!(:space) { create(:space, name: "MTC") }
  let!(:staff) { sign_in_as(:staff, space: space) }
  let(:earlier) { create(:user, :regular_user) }
  let(:later) { create(:user, :regular_user) }

  def visit(user, ended, where: space)
    create(:lab_session, user: user, space: where, sign_in_time: ended - 1.hour, sign_out_time: ended)
  end

  it "names this space and the end of each person's latest visit to it, the latest first" do
    visit(earlier, 3.hours.ago)
    visit(later, 2.hours.ago)
    visit(earlier, 1.minute.ago, where: create(:space, name: "Elsewhere"))

    get "/staff_dashboard/refresh_tables"

    rows = Nokogiri::HTML(json["signed_out"]).css("tr.add-rows")
    ends = rows.map { |row| row.at_css(".sign_out_time-cell").text.squish }
    expect(ends).to eq(["about 2 hours ago at MTC", "about 3 hours ago at MTC"])
  end

  # The "Last Seen" cell of the person's row in the signed-out table.
  def last_seen(html, user)
    row = Nokogiri::HTML(html).css("#signed-out-users tbody tr").find { |tr| tr.at_css("a").text.strip == user.name }
    row.css("td")[2].text.squish
  end

  # Left this space an hour ago and was never here before; left it two hours ago after a visit elsewhere; left it
  # three hours ago and was elsewhere since.
  def three_who_left
    first_timer, traveller, moved_on = create_list(:user, 3, :regular_user)
    visit_in_turn(first_timer, traveller, moved_on)
    { first_timer => "about 1 hour ago at MTC", traveller => "about 2 hours ago at MTC",
      moved_on => "about 3 hours ago at MTC" }
  end

  def visit_in_turn(first_timer, traveller, moved_on)
    other = create(:space, name: "Elsewhere")
    visit(first_timer, 1.hour.ago)
    visit(traveller, 3.days.ago, where: other)
    visit(traveller, 2.hours.ago)
    visit(moved_on, 3.hours.ago)
    visit(moved_on, 1.minute.ago, where: other)
  end

  def check_last_seen(html, expected)
    expect(expected.keys.index_with { |user| last_seen(html, user) }).to eq(expected)
  end

  it "says on the dashboard page when each person left this space" do
    expected = three_who_left

    get "/staff_dashboard"

    check_last_seen(response.body, expected)
  end

  it "says the same in the live broadcast" do
    expected = three_who_left

    stream = StaffDashboardChannel.table_stream(space.id, :en)

    expect { StaffDashboardChannel.broadcast_table_updates(space.id) }
      .to(have_broadcasted_to(stream).from_channel(Turbo::StreamsChannel)
        .with { |html| check_last_seen(html, expected) })
  end
end
