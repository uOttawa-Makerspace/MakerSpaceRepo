# frozen_string_literal: true

require "rails_helper"

# While a feed of a calendar page is on its way a sign says so, and a feed that failed is named in a line until it
# answers again. The calendar stays where it is, and the feeds that did answer stay drawn.
RSpec.describe "What a calendar page says about its feeds", type: :system, skip_bullet: true do
  include_context "with the browser in Toronto time"

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let(:starts) { Time.find_zone!("America/Toronto").local(2027, 3, 16, 10) }

  before do
    create(:staff_space, user: admin, space: space)
    create(:event, space: space, title: "Morning shift", event_type: "shift", draft: false,
                   start_time: starts, end_time: starts + 2.hours)
    create(:staff_unavailability, user: admin, title: "Dentist", start_time: starts + 1.day,
                                  end_time: starts + 1.day + 1.hour)
  end

  def open_calendar(path)
    log_in_as(admin, to: path)
    expect(page).to have_css("#calendar .fc-toolbar-title", text: "Mar 14 – 20, 2027")
    expect(page).to have_no_css(".calendar-frame-loading")
  end

  # Keeps every request the page sends from now on until release_feeds.
  def hold_feeds
    page.execute_script(<<~JS)
      const send = window.fetch;
      const held = [];
      window.fetch = (...request) => new Promise((resolve) => held.push(() => resolve(send(...request))));
      window.releaseFeeds = () => { window.fetch = send; held.forEach((go) => go()); };
    JS
  end

  # Where the calendar is on the page, however far the page is scrolled.
  def calendar_top
    page.evaluate_script("document.getElementById('calendar').getBoundingClientRect().top + window.scrollY")
  end

  def block(*patterns)
    page.driver.browser.execute_cdp("Network.enable")
    page.driver.browser.execute_cdp("Network.setBlockedURLs", urls: patterns)
  end

  after { block }

  def next_week
    find("#calendar .fc-next-button").click
    expect(page).to have_css("#calendar .fc-toolbar-title", text: "Mar 21 – 27, 2027")
  end

  def previous_week
    find("#calendar .fc-prev-button").click
    expect(page).to have_css("#calendar .fc-toolbar-title", text: "Mar 14 – 20, 2027")
  end

  {
    "admin calendar" => :admin_calendar_index_path,
    "staff work calendar" => :staff_my_calendar_index_path,
    "unavailabilities page" => :staff_unavailabilities_path
  }.each do |name, route|
    it "shows a sign while the #{name} loads another week, without moving it", js: true do
      open_calendar(public_send(route, date: "2027-03-16"))
      top = calendar_top
      hold_feeds

      next_week

      expect(page).to have_css(".calendar-frame-loading")
      expect(calendar_top).to eq(top)
      page.execute_script("window.releaseFeeds()")
      expect(page).to have_no_css(".calendar-frame-loading")
    end
  end

  it "names the feed the admin calendar could not load, and keeps the others drawn", js: true, js_errors: :allow do
    block("*/admin/events/json/*")
    open_calendar(admin_calendar_index_path(date: "2027-03-16"))

    expect(page).to have_css("[role=status]", text: "Events could not be loaded.")
    expect(page).to have_css(".fc-event", text: "Dentist")
    expect(page).to have_no_css(".fc-event", text: "Morning shift")
    expect(page).to have_no_text("Unavailabilities could not be loaded")

    block
    next_week
    previous_week

    expect(page).to have_css(".fc-event", text: "Morning shift")
    expect(page).to have_no_text("could not be loaded")
  end

  {
    "staff work calendar" => [:staff_my_calendar_index_path, "*/staff/my_calendar/json/*",
                              "Your work schedule could not be loaded."],
    "unavailabilities page" => [:staff_unavailabilities_path, "*/staff/unavailabilities/json*",
                                "Your calendar could not be loaded."]
  }.each do |name, (route, feed, line)|
    it "says that the #{name} could not load its feed, until it does", js: true, js_errors: :allow do
      block(feed)
      open_calendar(public_send(route, date: "2027-03-16"))
      expect(page).to have_css("[role=status]", text: line)

      block
      next_week

      expect(page).to have_no_text("could not be loaded")
    end
  end

  it "writes the line in French on a French page", js: true, js_errors: :allow do
    block("*/staff/my_calendar/json/*")

    log_in_as(admin, to: staff_my_calendar_index_path(locale: :fr))

    expect(page).to have_css("[role=status]", text: "Votre horaire de travail n'a pas pu être chargé.")
  end
end
