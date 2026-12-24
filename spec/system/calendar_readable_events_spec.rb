# frozen_string_literal: true

require "rails_helper"

# The text of an event is black or white, whichever reads on the staff colour behind it, and an unavailability on the
# admin calendar is a faded strip with the name only.
RSpec.describe "Readable events on the calendars", type: :system, skip_bullet: true do
  include_context "with the browser in Toronto time"

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let!(:yara) { staff_with("Yara Yellow", "#ffd700") }
  let!(:dana) { staff_with("Dana Dark", "#1b1464") }

  before { create(:staff_space, user: admin, space: space) }

  def staff_with(name, color)
    create(:user, :staff, name: name, space_id: space.id).tap do |user|
      create(:staff_space, user: user, space: space, color: color)
    end
  end

  def at(hour) = Time.find_zone!("America/Toronto").local(2027, 3, 16, hour)

  def shift(title, hour, *people)
    event = create(:event, space: space, title: title, event_type: "shift", draft: false,
                           start_time: at(hour), end_time: at(hour + 1))
    people.each { |user| create(:event_assignment, event: event, user: user) }
  end

  def style_of(element, property) = element.evaluate_script("getComputedStyle(this).#{property}")

  def title_of(text) = find("#calendar .fc-event", text: text).find(".fc-event-title")

  it "writes black on a light colour, white on a dark one and gives stripes of both a background", js: true do
    shift("Light shift", 9, yara)
    shift("Dark shift", 11, dana)
    shift("Mixed shift", 13, yara, dana)

    log_in_as(admin, to: staff_my_calendar_index_path(date: "2027-03-16"))

    expect(style_of(title_of("Light shift"), "color")).to eq("rgb(0, 0, 0)")
    expect(style_of(title_of("Dark shift"), "color")).to eq("rgb(255, 255, 255)")
    expect(style_of(title_of("Mixed shift"), "color")).to eq("rgb(255, 255, 255)")
    expect(style_of(title_of("Mixed shift"), "backgroundColor")).to eq("rgba(0, 0, 0, 0.75)")
  end

  it "draws an unavailability as a thin strip with the name only, its title kept for screen readers", js: true do
    create(:staff_unavailability, user: yara, title: "Lecture", start_time: at(9), end_time: at(12))
    shift("Morning shift", 9, dana)

    log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-16"))
    strip = find("#calendar .fc-timegrid-event.unavailability")
    morning = find("#calendar .fc-timegrid-event", text: "Morning shift")

    expect(strip.find(".fc-event-title").text).to eq("Yara Yellow")
    said = /9:00 - 12:00 .*Yara Yellow - Lecture/
    expect(strip).to have_css(".visually-hidden", text: said, visible: :all)
    expect(strip).to have_no_css(".fc-event-time")
    expect(strip.evaluate_script("this.offsetWidth")).to be < morning.evaluate_script("this.offsetWidth") / 2
    strip.hover
    expect(page).to have_css(".tooltip", text: said)
  end

  it "says an unavailability's time before the name in month view, and gives every strip an edge", js: true do
    create(:staff_unavailability, user: staff_with("Wen White", "#ffffff"), title: "Clinic",
                                  start_time: at(9), end_time: at(12))

    log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-16"))
    expect(style_of(find("#calendar .fc-timegrid-event.unavailability"), "boxShadow")).to include("0px 0px 0px 1px")
    find("#calendar .fc-dayGridMonth-button").click

    expect(page).to have_css("#calendar .fc-dayGridMonth-view .unavailability")
    expect(find("#calendar .unavailability .fc-event-title").text).to eq("9a Wen White")
  end

  it "keeps a click on a strip opening its dialog", js: true do
    create(:staff_unavailability, user: yara, title: "Lecture", start_time: at(9), end_time: at(12))
    log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-16"))
    wait_for_admin_calendar_scripts

    find("#calendar .fc-timegrid-event.unavailability").click

    expect(page).to have_css("#eventModal.show")
  end
end
