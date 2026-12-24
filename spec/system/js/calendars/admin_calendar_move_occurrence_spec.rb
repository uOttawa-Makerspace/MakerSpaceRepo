# frozen_string_literal: true

require "rails_helper"

# "Update this event" on the admin calendar with another date in the dialog: the occurrence that was opened is the one
# that moves. The calendar draws an event series itself, so the start the dialog posts is the browser's.
RSpec.describe "Admin calendar: moving one occurrence to another date", type: :system do
  include ActiveSupport::Testing::TimeHelpers

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }

  before do
    create(:staff_space, user: admin, space: space)
    create(:event, space: space, title: "Open lab", event_type: "other", draft: false,
                   start_time: Time.zone.local(2027, 3, 15, 10), end_time: Time.zone.local(2027, 3, 15, 11),
                   recurrence_rule: "DTSTART:20270315T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO")
  end

  around { |example| travel_to(Time.zone.local(2027, 3, 16, 12)) { example.run } }

  def occurrence_on(date)
    ".fc-timegrid-col[data-date='#{date}'] .fc-timegrid-event"
  end

  def all_day_on(date)
    ".fc-daygrid-day[data-date='#{date}'] .fc-daygrid-event"
  end

  def open_week
    week = { fullCalendarDefaultDateAdmin: CalendarJsHelpers::WEEK_MIDDAY }
    log_in_as(admin, to: admin_calendar_index_path, local_storage: week)
    wait_for_admin_calendar_scripts
  end

  it "empties the Monday, shows it on the Tuesday and keeps the next Monday", js: true, skip_bullet: true,
                                                                            browser_zone: "America/Toronto" do
    open_week
    page.find(occurrence_on("2027-03-15"), text: "Open lab").click
    expect(page).to have_css("#eventModal[data-shown='true']")

    fill_datetime "start_time_field", "2027-03-16T10:00"
    fill_datetime "end_time_field", "2027-03-16T11:00"
    find("#update_dropdown > button").click
    choose "update_this"
    click_button "Update"

    expect_saved_in_place
    expect(page).to have_css(occurrence_on("2027-03-16"), text: "Open lab")
    expect(page).to have_no_css(occurrence_on("2027-03-15"))

    find(".fc-next-button").click
    expect(page).to have_css(occurrence_on("2027-03-22"), text: "Open lab")
  end

  it "moves one day of an all-day series", js: true, skip_bullet: true, browser_zone: "America/Toronto" do
    series = create(:event, space: space, title: "Open house", event_type: "other", draft: false,
                            start_time: Time.zone.local(2027, 3, 17), end_time: Time.zone.local(2027, 3, 18),
                            recurrence_rule: "DTSTART:20270317T040000Z\nRRULE:FREQ=WEEKLY;BYDAY=WE")
    open_week
    page.find(all_day_on("2027-03-17"), text: "Open house").click
    expect(page).to have_css("#eventModal[data-shown='true']")
    expect(page).to have_checked_field("all_day_checkbox")

    fill_datetime "start_time_field", "2027-03-18T00:00"
    find("#update_dropdown > button").click
    click_button "Update"

    expect_saved_in_place
    expect(page).to have_css(all_day_on("2027-03-18"), text: "Open house")
    expect(page).to have_no_css(all_day_on("2027-03-17"), text: "Open house")
    expect(series.reload.recurrence_rule).to end_with("\nEXDATE:20270317T040000Z")
    one_off = Event.where(title: "Open house", recurrence_rule: nil).sole
    expect([one_off.start_time, one_off.end_time]).to eq([Time.zone.local(2027, 3, 18), Time.zone.local(2027, 3, 19)])
  end
end
