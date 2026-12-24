# frozen_string_literal: true

require "rails_helper"

# The admin calendar, the staff work calendar and the unavailabilities page open on the current week, and keep the
# week they are taken to in their address (date=), so a reload or a shared link shows it again. Today is the real
# one, in Toronto, for the server and the browser; the weeks named by date are in 2025, past for good, so that
# none of them is ever the current one.
RSpec.describe "The date in a calendar's address", type: :system do
  include_context "with the browser in Toronto time"

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let(:today) { Time.find_zone!("America/Toronto").today }

  before { create(:staff_space, user: admin, space: space) }

  def address_params
    Rack::Utils.parse_query(URI.parse(page.current_url).query.to_s)
  end

  # The arrows take the calendar to the first day of the week or month they show.
  def weeks_from_today(count)
    (today + (count * 7)).beginning_of_week(:sunday)
  end

  # A draft of the week of 23 March 2025, without which the publish menu offers nothing to confirm.
  def draft_in_the_week_of_23_march
    start = Time.zone.local(2025, 3, 25, 10)
    create(:event, :draft, space: space, start_time: start, end_time: start + 1.hour)
  end

  def expect_week_of(day)
    expect(page).to have_css("#calendar .fc-timegrid-col[data-date='#{day.iso8601}']", visible: :all)
  end

  def expect_address_date(day)
    wait_until("expected the address to hold date=#{day&.iso8601.inspect}, not #{address_params['date'].inspect}") do
      address_params["date"] == day&.iso8601
    end
  end

  def press(button, times: 1)
    times.times { find("#calendar .fc-#{button}-button").click }
  end

  def admin_calendar_is_shown(day)
    expect_week_of(day)
    wait_for_admin_calendar_scripts
  end

  {
    "admin calendar" => [:admin_calendar_index_path, "fullCalendarDefaultDateAdmin"],
    "staff work calendar" => [:staff_my_calendar_index_path, "fullCalendarDefaultDateStaffCalendar"],
    "unavailabilities page" => [:staff_unavailabilities_path, "fullCalendarDefaultDateStaffUnavailabilities"]
  }.each do |name, (route, old_key)|
    describe "on the #{name}" do
      let(:path) { public_send(route) }

      it "opens on the current week though an older version remembered another", js: true, skip_bullet: true do
        log_in_as(admin)
        page.execute_script("localStorage.setItem(arguments[0], '2025-01-15T12:00:00.000Z')", old_key)
        visit path

        expect_week_of(today)
        expect(address_params).not_to have_key("date")
      end

      it "keeps a past week in the address, so a reload shows it again", js: true, skip_bullet: true do
        log_in_as(admin, to: path)
        press("prev", times: 5)
        expect_week_of(weeks_from_today(-5))
        expect_address_date(weeks_from_today(-5))

        page.refresh

        expect_week_of(weeks_from_today(-5))
        expect_address_date(weeks_from_today(-5))
      end

      it "leaves no date in the address on the current week", js: true, skip_bullet: true do
        log_in_as(admin, to: path)
        press("next")
        expect_address_date(weeks_from_today(1))
        press("prev")

        expect_week_of(today)
        expect_address_date(nil)
      end
    end
  end

  it "shows today again on coming back to the page without a date", js: true, skip_bullet: true do
    log_in_as(admin, to: staff_my_calendar_index_path)
    press("prev", times: 3)
    expect_address_date(weeks_from_today(-3))

    visit staff_dashboard_index_path
    visit staff_my_calendar_index_path

    expect_week_of(today)
  end

  ["banana", "", "5"].each do |date|
    it "shows the current week for date=#{date.inspect}, and takes it away", js: true, skip_bullet: true do
      log_in_as(admin, to: admin_calendar_index_path(date: date))

      admin_calendar_is_shown(today)
      expect_address_date(nil)
    end
  end

  def expect_month(title)
    expect(page).to have_css("#calendar .fc-dayGridMonth-view")
    expect(page).to have_css("#calendar .fc-toolbar-title", text: title)
  end

  def expect_address_view(view)
    wait_until("expected the address to hold view=#{view.inspect}, not #{address_params['view'].inspect}") do
      address_params["view"] == view
    end
  end

  it "reloads in month view on the month that was looked at, and back in week view", js: true, skip_bullet: true do
    log_in_as(admin, to: admin_calendar_index_path(date: "2025-03-18"))
    admin_calendar_is_shown(Date.new(2025, 3, 18))
    press("dayGridMonth")
    expect_month("March 2025")
    expect_address_view("month")
    expect_address_date(Date.new(2025, 3, 18))
    press("next")
    expect_month("April 2025")
    expect_address_date(Date.new(2025, 4, 1))
    page.refresh

    expect_month("April 2025")
    expect_address_view("month")

    press("timeGridWeek")
    expect_week_of(Date.new(2025, 4, 1))
    expect_address_view(nil)
  end

  it "keeps month view on the current month, with no date", js: true, skip_bullet: true do
    log_in_as(admin, to: staff_my_calendar_index_path(view: "month"))
    expect_month(today.strftime("%B %Y"))

    expect_address_view("month")
    expect_address_date(nil)
  end

  it "comes back to the month after the unavailability links are saved", js: true, skip_bullet: true do
    log_in_as(admin, to: staff_unavailabilities_path(date: "2025-03-18", view: "month"))
    expect_month("March 2025")
    press("next")
    expect_address_date(Date.new(2025, 4, 1))

    visit_with_turbo_and_wait("saved") { click_button "Save Calendars" }

    expect(page).to have_text("External calendar links updated.")
    expect_month("April 2025")
    expect_address_view("month")
    expect_address_date(Date.new(2025, 4, 1))
  end

  it "shows the month again when Back restores the page", js: true, skip_bullet: true do
    log_in_as(admin, to: staff_my_calendar_index_path(date: "2025-03-18"))
    press("dayGridMonth")
    expect_address_view("month")

    leave_and_restore(staff_dashboard_index_path)

    expect_month("March 2025")
  end

  it "keeps the week when the calendar is refreshed from its button", js: true, skip_bullet: true do
    log_in_as(admin, to: admin_calendar_index_path(date: "2025-03-18"))
    admin_calendar_is_shown(Date.new(2025, 3, 18))
    press("next")
    expect_address_date(Date.new(2025, 3, 23))

    visit_with_turbo_and_wait("refreshed") { find("#refresh_calendar").click }

    expect_week_of(Date.new(2025, 3, 23))
    expect_address_date(Date.new(2025, 3, 23))
  end

  it "comes back to the week after publishing its drafts", js: true, skip_bullet: true do
    draft_in_the_week_of_23_march
    log_in_as(admin, to: admin_calendar_index_path(date: "2025-03-18"))
    admin_calendar_is_shown(Date.new(2025, 3, 18))
    press("next")
    expect_address_date(Date.new(2025, 3, 23))

    click_button "publish_drafts_button"
    click_button "Confirm Publish"

    expect(page).to have_text("event(s) published.")
    expect_week_of(Date.new(2025, 3, 23))
  end

  it "leaves the calendar on one Back after its drafts are published", js: true, skip_bullet: true do
    draft_in_the_week_of_23_march
    # a page with no live connection: one would log an error as the browser puts it aside
    log_in_as(admin, to: admin_announcements_path)
    visit admin_calendar_index_path(date: "2025-03-18")
    admin_calendar_is_shown(Date.new(2025, 3, 18))
    press("next")
    expect_address_date(Date.new(2025, 3, 23))
    click_button "publish_drafts_button"
    visit_with_turbo_and_wait("published") { click_button "Confirm Publish" }
    expect(page).to have_text("event(s) published.")
    expect_week_of(Date.new(2025, 3, 23))

    page.go_back

    expect(page).to have_current_path(admin_announcements_path)
  end

  it "keeps the week and the filters on screen when the language is switched", js: true, skip_bullet: true do
    log_in_as(admin, to: admin_calendar_index_path(date: "2025-03-18"))
    admin_calendar_is_shown(Date.new(2025, 3, 18))
    press("next")
    uncheck "checkbox-all-events", allow_label_click: true
    expect_address_date(Date.new(2025, 3, 23))

    click_button I18n.t("name", locale: :fr)

    expect(page).to have_css("html[lang='fr']")
    expect_week_of(Date.new(2025, 3, 23))
    expect_address_date(Date.new(2025, 3, 23))
    expect(page).to have_unchecked_field("checkbox-all-events", visible: :all)
  end

  describe "with the admin calendar's filters" do
    before do
      day = Time.find_zone!("America/Toronto").local(2025, 3, 18)
      create(:event, space:, title: "Team sync", event_type: "meeting",
                     start_time: day + 10.hours, end_time: day + 11.hours)
    end

    def open_filtered(params = {})
      log_in_as(admin, to: admin_calendar_index_path(date: "2025-03-18", **params))
      admin_calendar_is_shown(Date.new(2025, 3, 18))
    end

    def expect_filtered_week(day = "2025-03-18")
      admin_calendar_is_shown(Date.iso8601(day))
      expect(page).to have_unchecked_field("checkbox-meeting", visible: :all)
      expect(page).to have_no_css(".fc-timegrid-event", text: "Team sync", visible: :all)
      expect(address_params).to include("date" => day, "hidden_events" => "meeting")
    end

    it "keeps the hidden boxes and the date together in the address", js: true, skip_bullet: true do
      open_filtered
      uncheck "checkbox-meeting", allow_label_click: true

      expect_filtered_week
      page.refresh
      expect_filtered_week
    end

    it "shows the date and filters of the address when Back restores the page", js: true, skip_bullet: true do
      open_filtered(hidden_events: "meeting")

      leave_and_restore(staff_dashboard_index_path)

      expect_filtered_week
    end

    it "leaves the page on one Back, however many filters were clicked", js: true, skip_bullet: true do
      # a page with no live connection: one would log an error as the browser puts it aside
      log_in_as(admin, to: admin_announcements_path)
      visit admin_calendar_index_path
      wait_for_admin_calendar_scripts
      uncheck "checkbox-meeting", allow_label_click: true
      check "checkbox-meeting", allow_label_click: true
      wait_until("expected the address to drop hidden_events") { !address_params.key?("hidden_events") }

      page.go_back

      expect(page).to have_current_path(admin_announcements_path)
    end

    it "shows the date and filters changed since the load when Back returns to it", js: true, skip_bullet: true do
      log_in_as(admin, to: admin_calendar_index_path)
      wait_for_admin_calendar_scripts
      visit admin_calendar_index_path(date: "2025-03-11")
      admin_calendar_is_shown(Date.new(2025, 3, 11))
      press("next")
      uncheck "checkbox-meeting", allow_label_click: true
      expect_address_date(Date.new(2025, 3, 16))

      turbo_visit_and_wait(staff_dashboard_index_path)
      go_back_and_wait

      expect_filtered_week("2025-03-16")
    end
  end
end
