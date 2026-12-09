# frozen_string_literal: true

require "rails_helper"

# FullCalendar draws its events, day numbers and buttons as links inside <main>.
# The accessibility rule that underlines links in running text must not reach
# them; a link in a paragraph keeps its underline. Read from the rendered page,
# not from the stylesheet source.
RSpec.describe "Calendar link style", type: :system do
  let(:hours_url) { "https://feeds.example.org/hours.ics" }
  let(:space) { create(:space, name: "Maker Hall") }

  before do
    create(:booking_status, :pending)
    create(:booking_status, :approved)
    StaffNeededCalendar.create!(calendar_url: hours_url, role: "open_hours", space_id: space.id, color: "#117733")
    feed = ics_feed(uid: "hours-1", summary: "Open", starts: Time.utc(2026, 1, 5, 14), ends: Time.utc(2026, 1, 5, 22), rrule: "FREQ=DAILY")
    allow(IcsFetcher).to receive(:get).with(hours_url, any_args).and_return(feed)
  end

  def underlined_calendar_links
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll(".fc a"))
        .filter(function (a) { return getComputedStyle(a).textDecorationLine !== "none"; })
        .map(function (a) { return a.outerHTML.slice(0, 120); })
    JS
  end

  def running_text_decoration
    page.evaluate_script('getComputedStyle(document.getElementById("running-text-link")).textDecorationLine')
  end

  # Links in running text, outside every calendar.
  def add_paragraph_link
    page.execute_script(<<~JS)
      var p = document.createElement("p");
      p.innerHTML = 'Running text with <a id="running-text-link" href="/">a link</a>.';
      document.querySelector("main").appendChild(p);
    JS
    expect(page).to have_css("main p #running-text-link")
  end

  def expect_calendar_links_plain(calendar_css)
    expect(page).to have_css("#{calendar_css} .fc-event", minimum: 1, visible: :all)
    expect(page).to have_css(".fc a", minimum: 2, visible: :all)
    expect(underlined_calendar_links).to eq([])
    add_paragraph_link
    expect(running_text_decoration).to eq("underline")
  end

  it "leaves the links of the home page calendar plain", js: true, skip_bullet: true do
    visit root_path
    expect_calendar_links_plain("#calendar")
  end

  it "leaves the links of the space hours calendar plain", js: true, skip_bullet: true do
    visit hours_path
    expect_calendar_links_plain("#calendar")
  end

  it "leaves the links of the MakerRoom booking calendar plain", js: true, skip_bullet: true do
    subspace = create(:sub_space, space: space, name: "Laser Room", approval_required: false)
    create(:sub_space_booking, sub_space: subspace, name: "Laser practice",
      start_time: ActiveSupport::TimeZone["Eastern Time (US & Canada)"].local(2027, 3, 16, 10),
      end_time: ActiveSupport::TimeZone["Eastern Time (US & Canada)"].local(2027, 3, 16, 11))
    log_in_as(create(:user, :regular_user, booking_approval: true), to: sub_space_booking_index_path(room: subspace.id, start: "2027-03-16"))
    expect_calendar_links_plain("#booked-calendar")
  end

  # The training session styles underline links in table headers (the sort links of the admin lists); calendars are
  # excluded from that rule, other tables are not.
  it "keeps the sort links in table headers outside calendars underlined", js: true, skip_bullet: true do
    log_in_as(create(:user, :admin), to: admin_users_path)
    expect(page).to have_css("table th a", minimum: 1)
    decorations = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("table th a")).filter(function (a) { return !a.closest(".fc"); })
        .map(function (a) { return getComputedStyle(a).textDecorationLine; })
    JS
    expect(decorations.uniq).to eq(["underline"])
  end
end
