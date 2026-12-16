# frozen_string_literal: true

require "rails_helper"

# The staff dashboard's tables follow a live stream. A change broadcast after the
# server rendered the page, but before the page's stream subscription was
# confirmed, never reaches the page: once the subscription is confirmed the
# dashboard loads its tables again, so the change still shows.
RSpec.describe "Staff dashboard tables when the live subscription is confirmed", type: :system do
  let(:space) { create(:space) }
  let(:staff) { create(:user, :staff, space: space) }
  let(:member) { create(:user, :regular_user, name: "Late Arrival") }
  let(:stream_open) { Concurrent::Event.new }
  let(:subscribe_requests) { Queue.new }
  let(:table_refreshes) { [] }

  # Holds every table stream subscription on the server until the example opens
  # it, so the example can change the space while the page is not subscribed yet.
  before do
    allow_any_instance_of(Turbo::StreamsChannel).to receive(:subscribed).and_wrap_original do |original| # rubocop:disable RSpec/AnyInstance -- the channel instance is created by the cable server
      subscribe_requests << true
      stream_open.wait(30)
      original.call
    end
  end

  # A held subscription never outlives its example.
  after { stream_open.set }

  # Counts the table reloads the dashboard asks for.
  around do |example|
    callback = lambda do |*, payload|
      table_refreshes << payload[:format] if payload[:controller] == "StaffDashboardController" && payload[:action] == "refresh_tables"
    end
    ActiveSupport::Notifications.subscribed(callback, "process_action.action_controller") { example.run }
  end

  def open_dashboard_with_subscription_held
    log_in_as(staff, to: staff_dashboard_index_path)
    expect(page).to have_css("#table-js-signed-in")
    wait_until("the table stream never asked to subscribe") { !subscribe_requests.empty? }
  end

  # Visits the path with Turbo in the same document and waits until it has loaded.
  def turbo_visit(path)
    page.execute_script(<<~JS, path)
      window.sameDocument = true;
      document.documentElement.dataset.visited = "";
      document.addEventListener("turbo:load", () => {
        document.documentElement.dataset.visited = "done";
      }, { once: true });
      Turbo.visit(arguments[0]);
    JS
    expect(page).to have_css("html[data-visited='done']", visible: :all)
    expect(page).to have_no_css("#table-js-signed-in")
  end

  # A sign-in recorded and broadcast while the page's subscription is still held.
  def sign_in_member_and_broadcast
    LabSession.sign_in(member, space)
    StaffDashboardChannel.broadcast_table_updates(space.id)
  end

  it "shows a sign-in broadcast before the subscription was confirmed" do
    open_dashboard_with_subscription_held
    sign_in_member_and_broadcast
    expect(page).to have_no_css("#table-js-signed-in", text: "Late Arrival")

    stream_open.set

    expect(page).to have_css("#table-js-signed-in", text: "Late Arrival")
    expect(page).to have_css("#SpaceUserCount", text: /\b1\b/)
  end

  it "shows a sign-out broadcast before the subscription was confirmed" do
    LabSession.sign_in(member, space)
    open_dashboard_with_subscription_held
    expect(page).to have_css("#table-js-signed-in", text: "Late Arrival")

    LabSession.sign_out(member, space)
    StaffDashboardChannel.broadcast_table_updates(space.id)
    stream_open.set

    expect(page).to have_no_css("#table-js-signed-in", text: "Late Arrival")
    expect(page).to have_css("#staffDashboardSignedOutTable", text: "Late Arrival")
  end

  # The dashboard keeps no copy in Turbo's cache (its tables are DataTables), so
  # Back loads it again in the same document, and its new subscription has the
  # same gap as a first visit.
  it "shows a sign-in broadcast before the subscription was confirmed after going Back, loading the tables once per page" do
    stream_open.set
    log_in_as(staff, to: staff_dashboard_index_path)
    wait_until("the dashboard never loaded its tables") { table_refreshes.size == 1 }
    turbo_visit(staff_training_sessions_path)

    stream_open.reset
    subscribe_requests.clear
    page.go_back
    expect(page).to have_css("#table-js-signed-in")
    wait_until("the table stream never asked to subscribe again") { !subscribe_requests.empty? }
    sign_in_member_and_broadcast
    expect(page).to have_no_css("#table-js-signed-in", text: "Late Arrival")

    stream_open.set

    expect(page).to have_css("#table-js-signed-in", text: "Late Arrival")
    expect(page.evaluate_script("window.sameDocument")).to be(true)
    expect(table_refreshes).to eq(%i[turbo_stream turbo_stream])
  end
end
