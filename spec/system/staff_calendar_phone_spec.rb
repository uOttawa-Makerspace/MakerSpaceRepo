# frozen_string_literal: true

require "rails_helper"

# Below 768px the staff's work schedule shows one day or a list of the week (phone_calendar.ts).
RSpec.describe "The staff's work schedule on a phone", type: :system, skip_bullet: true do
  include_context "with the calendar of a space"
  include_context "with a phone to leave"

  let!(:yara) { staff_with("Yara Yellow", "#ffd700") }

  before do
    browser_today(Date.new(2027, 1, 6))
    shift("Build shift", 8, yara, hours: 3)
    shift("Other shift", 13)
  end

  def open_page(path)
    log_in_as(yara, to: path)
    expect(page).to have_css("#calendar .fc-view")
  end

  it "shows the work schedule as a day or a list, with its own button", js: true do
    as_a_phone
    open_page(staff_my_calendar_index_path(date: "2027-03-16"))

    expect(page).to have_css("#calendar .fc-timeGridDay-view .fc-timegrid-event", count: 2)
    view_button("List").click
    expect(page).to have_css("#calendar .fc-list-event", count: 2)
    button = find("#calendar .fc-toggleOthersShifts-button")
    expect(button.evaluate_script("this.offsetHeight")).to be >= 44
    button.click
    expect(page).to have_css("#calendar .fc-list-event", count: 1, text: "Build shift")
    expect(page).to have_css("#calendar .fc-toggleOthersShifts-button", text: "Show All Shifts")
    expect(past_the_window).to eq([])
  end

  it "lists what each shift is about, with no room kept for a count", js: true do
    Event.find_by!(title: "Build shift").update!(description: "Bring the blue bins")
    as_a_phone(width: 320, height: 640)
    open_page(staff_my_calendar_index_path(date: "2027-03-16", view: "list"))

    expect(page).to have_css("#calendar .fc-list-event", text: "Bring the blue bins")
    expect(page).to have_no_css("#calendar .phone-row-away", visible: :all)
    expect(past_the_window).to eq([])
  end

  [768, 1280].each do |width|
    it "leaves the page as it was at #{width}px", js: true do
      page.current_window.resize_to(width, 900)
      open_page(staff_my_calendar_index_path(date: "2027-03-16"))

      expect(page).to have_css("#calendar .fc-timeGridWeek-view")
      expect(all("#calendar .fc-toolbar button").map(&:text).compact_blank).to include("week", "month")
      expect(page).to have_no_css(".calendar-phone-head, .calendar-phone", visible: :visible)
    end
  end
end
