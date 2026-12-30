# frozen_string_literal: true

require "rails_helper"

# Below 768px the staff's own unavailabilities show one day or a list of the week (phone_calendar.ts).
RSpec.describe "The staff's unavailabilities on a phone", type: :system, skip_bullet: true do
  include_context "with the calendar of a space"
  include_context "with a phone to leave"

  let!(:yara) { staff_with("Yara Yellow", "#ffd700") }

  before do
    browser_today(Date.new(2027, 1, 6))
    away(yara, 15, 16, title: "Class")
  end

  def open_page(path)
    log_in_as(yara, to: path)
    expect(page).to have_css("#calendar .fc-view")
  end

  it "lists an absence as away, with its title, and opens it", js: true do
    as_a_phone(width: 360, height: 640)
    open_page(staff_unavailabilities_path(date: "2027-03-16", view: "list"))

    expect(page).to have_css("#calendar .fc-list-event", count: 1)
    expect(find("#calendar .fc-list-event").text.squish).to eq("3:00pm - 4:00pm Away Class")
    expect(past_the_window).to eq([])
    find("#calendar .phone-row-words").click
    expect(page).to have_css("#unavailabilityModal.show")
    expect(find("#unavailabilityModal #title", visible: :all).value).to eq("Class")
  end

  it "adds an absence from the head's button and from a tap on a free time", js: true do
    as_a_phone
    open_page(staff_unavailabilities_path(date: "2027-03-16"))
    expect(page).to have_no_css("#addUnavailabilityButton")

    head.find("button", text: "+ Add").click
    expect(page).to have_css("#unavailabilityModal.show")
    expect(find("#unavailabilityModal .modal-content").evaluate_script("this.offsetWidth")).to eq(390)
    times = %w[start_time_field end_time_field].map { |id| field_value(id) }
    expect(times).to eq(%w[2027-03-16T09:00 2027-03-16T10:00])
    wait_for_page_settled
    accept_confirm { find("#unavailabilityModal .modal-header .btn-close").click }
    expect(page).to have_no_css("#unavailabilityModal.show")

    expect(page).to have_css(".calendar-phone-action:focus")

    wait_for_page_settled
    tap_at(*point_at("13:00"))
    expect(page).to have_css("#unavailabilityModal.show")
    times = %w[start_time_field end_time_field].map { |id| field_value(id) }
    expect(times).to eq(%w[2027-03-16T13:00 2027-03-16T14:00])
    wait_for_page_settled
    accept_confirm { find("#unavailabilityModal .modal-header .btn-close").click }
    expect(page).to have_css(".calendar-phone-action:focus")
  end

  it "keeps the head inside 320px in French, whatever the month", js: true do
    as_a_phone(width: 320, height: 640)
    open_page(staff_unavailabilities_path(date: "2026-12-16", locale: "fr"))

    expect(head.find(".calendar-phone-action").text).to eq("+ Ajouter")
    expect(head.find(".calendar-phone-action")["aria-label"]).to eq("+ Ajouter une absence")
    expect(past_the_window).to eq([])
    expect(past_the_window_in_any_month(2027)).to eq([])
  end

  it "shows a refusal after Save with the custom values open", js: true do
    as_a_phone(width: 390, height: 640)
    open_page(staff_unavailabilities_path(date: "2027-03-16"))
    find("#calendar .fc-timegrid-event", text: "Class").click
    expect(page).to have_css("#unavailabilityModal.show")
    wait_for_page_settled
    open_custom_values
    StaffUnavailability.sole.update_columns(start_time: at(17), end_time: at(18))

    within("#unavailabilityModal") { click_button "Update" }

    wait_until("the refusal is not in sight") { in_sight?("#calendar_dialog_alert .alert-danger") }
  end

  def save_point
    find("#unavailabilityModal .modal-footer [type=submit]").evaluate_script(
      "(({ left, top, width, height }) => [left + width / 2, top + height / 2])(this.getBoundingClientRect())"
    )
  end

  def close_the_form
    wait_for_page_settled
    accept_confirm { find("#unavailabilityModal .modal-header .btn-close").click }
    expect(page).to have_no_css("#unavailabilityModal.show")
  end

  # With reduced motion the dialog is there at once, under the finger that opened it.
  it "saves nothing from the tap that opens the form where its Save appears", js: true do
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia",
                                    features: [{ name: "prefers-reduced-motion", value: "reduce" }])
    as_a_phone
    open_page(staff_unavailabilities_path(date: "2027-03-16"))
    head.find(".calendar-phone-action").click
    expect(page).to have_css("#unavailabilityModal.show")
    across, down = save_point
    close_the_form

    10.times do
      _, height = point_at_height("10:00", down)
      tap_at(across, height)
      expect(page).to have_css("#unavailabilityModal.show")
      wait_for_page_settled
      expect(StaffUnavailability.count).to eq(1)
      close_the_form
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [])
  end

  it "keeps overlapping absences drawn over each other once a phone is turned wide", js: true do
    away(yara, 14, 17, title: "Work")
    page.current_window.resize_to(844, 900)
    open_page(staff_unavailabilities_path(date: "2027-03-16"))
    widths = lambda do
      all("#calendar .fc-timegrid-event-harness", count: 2).map { |box| box.evaluate_script("this.offsetWidth") }
    end
    before = widths.call

    as_a_phone
    expect(page).to have_css("#calendar .fc-timeGridDay-view")
    as_a_phone(width: 844, height: 900)
    expect(page).to have_css("#calendar .fc-timeGridWeek-view")

    after = widths.call
    expect(after.zip(before).map { |now, was| (now - was).abs }.max).to be <= 2
  end

  [768, 1280].each do |width|
    it "leaves the page as it was at #{width}px", js: true do
      page.current_window.resize_to(width, 900)
      open_page(staff_unavailabilities_path(date: "2027-03-16"))

      expect(page).to have_css("#calendar .fc-timeGridWeek-view")
      expect(all("#calendar .fc-toolbar button").map(&:text).compact_blank).to include("week", "month")
      expect(page).to have_css("#addUnavailabilityButton")
      expect(page).to have_no_css(".calendar-phone-head, .calendar-phone", visible: :visible)
    end
  end
end
