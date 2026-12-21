# frozen_string_literal: true

require "rails_helper"

# The "Add Event" modal of the admin calendar (calendar_helper.js
# addEventClick / eventCreate, manage_calendar_events.js). The week shown is
# Sun 2027-03-14 .. Sat 2027-03-20. The modal reads and writes its
# datetime-local fields in Toronto wall-clock time, like the calendar, whatever
# the zone of the browser.

RSpec.describe "Admin calendar: creating events", type: :system do
  include ActiveSupport::Testing::TimeHelpers

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let!(:worker) { create(:user, :staff, name: "Wanda Worker", space_id: space.id) }

  before do
    create(:staff_space, user: admin, space: space)
    create(:staff_space, user: worker, space: space, color: "#cc3300")
  end

  around { |ex| travel_to(Time.zone.local(2027, 3, 16, 12)) { ex.run } }

  # The event modal asks the server to rank the staff (staff_conflicts); this refuses every such request.
  def fail_staff_ranking
    @refuse_ranking_script = page.driver.browser.execute_cdp(
      "Page.addScriptToEvaluateOnNewDocument",
      source: <<~JS
        (() => {
          const originalFetch = window.fetch;
          window.fetch = (url, ...rest) =>
            String(url).includes("/admin/calendar/staff_conflicts")
              ? Promise.resolve(new Response(null, { status: 500 }))
              : originalFetch(url, ...rest);
        })();
      JS
    )["identifier"]
  end

  after do
    next unless @refuse_ranking_script

    page.driver.browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: @refuse_ranking_script)
  end

  def open_admin_calendar
    log_in_as(admin, to: admin_calendar_index_path, local_storage: { fullCalendarDefaultDateAdmin: CalendarJsHelpers::WEEK_MIDDAY })
    expect(page).to have_css("#calendar .fc-toolbar-title", text: "Mar 14 – 20, 2027")
    wait_for_admin_calendar_scripts
  end

  # Drags down a Thursday slot; the block runs while the button is still held.
  def drag_a_range
    slot = find(".fc-timegrid-col[data-date='2027-03-18'] .fc-timegrid-col-frame", visible: :all)
    action = page.driver.browser.action.move_to(slot.native).click_and_hold.move_by(0, 60)
    action.perform
    begin
      yield if block_given?
    ensure
      page.driver.browser.action.release.perform
    end
  end

  def open_add_modal
    click_button "+ Add Event"
    # shown (not just opening): a modal still fading in ignores a close request
    expect(page).to have_css("#eventModal[data-shown='true']")
  end

  # The calendar scripts stay registered after Turbo leaves the page (the admin
  # layout does not force a reload); the console guard fails this example if
  # they run, and throw, on the next page.
  it "leaves no console errors when Turbo moves on to another admin page", js: true do
    open_admin_calendar
    page.execute_script("window.sameDocument = true")
    # resolves after every turbo:load listener of the new page has run
    page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      document.addEventListener("turbo:load", () => setTimeout(done, 0), { once: true });
      Turbo.visit("#{admin_announcements_path}");
    JS

    expect(page).to have_current_path(admin_announcements_path)
    expect(page.evaluate_script("window.sameDocument")).to be(true)
  end

  def confirm_modal_hidden
    expect(page).to have_no_css("#eventModal.show")
  end

  it "enables the Add Event button and marks the modal ready once the page script has attached its handlers", js: true, skip_bullet: true do
    log_in_as(admin, to: admin_calendar_index_path)

    expect(page).to have_css("#eventModal[data-ready='true']", visible: :all)
    expect(page).to have_button("+ Add Event", disabled: false)
  end

  def open_staff_options
    find("#staff_select_container .ts-control").click
    find("#staff_select_container .ts-dropdown")
  end

  it "tells the admin and still lists the staff when the staff availability cannot be loaded", js: true, js_errors: :allow, skip_bullet: true do
    fail_staff_ranking
    open_admin_calendar
    open_add_modal

    expect(page).to have_css("#staff_load_error[role='alert']", text: "staff availability could not be loaded")
    expect(open_staff_options).to have_css(".option", text: "Wanda Worker")
    expect(page).to have_button("+ Add Event", disabled: false)
  end

  it "opens the modal with the dragged start time once the page is ready", js: true, skip_bullet: true do
    open_admin_calendar
    drag_a_range

    expect(page).to have_css("#eventModal[data-shown='true']")
    expect(field_value("start_time_field")).to start_with("2027-03-18T")
  end

  it "opens the add modal with a draft save button, one-hour default times and no type chosen", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal

    expect(page).to have_css("#eventModalLabel", text: "Add Event")
    expect(find("#save_button").value).to eq("Save Draft")
    expect(find("#event_type_select").value).to eq("")
    start_ms = page.evaluate_script("new Date(document.getElementById('start_time_field').value).getTime()")
    end_ms = page.evaluate_script("new Date(document.getElementById('end_time_field').value).getTime()")
    expect(end_ms - start_ms).to eq(3_600_000)
    expect(page).to have_css("#time_error.d-none", visible: :all)
    expect(page).to have_css("#publish_and_delete_forms", visible: :hidden)
  end

  it "saves a draft event with the typed times, the chosen type and the assigned staff member", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:00")
    fill_datetime("end_time_field", "2027-03-17T11:30")
    select "Meeting", from: "event_type_select"
    find("#staff_select + .ts-wrapper .ts-control").click
    find(".ts-dropdown .option", text: "Wanda Worker").click
    find("#title", visible: :all).execute_script("this.value = 'Planning chat'")
    click_button "Save Draft"

    expect_flash("Event created successfully.")
    expect_saved_in_place
    expect(page).to have_css(".fc-timegrid-event", text: "Planning chat", visible: :all)
    event = Event.find_by!(title: "Planning chat")
    expect(event.event_type).to eq("meeting")
    expect(event.draft).to be(true)
    expect(event.space_id).to eq(space.id)
    expect(event.start_time).to eq(toronto_utc("2027-03-17T10:00"))
    expect(event.end_time).to eq(toronto_utc("2027-03-17T11:30"))
    expect(event.recurrence_rule).to be_nil
    expect(event.users).to contain_exactly(worker)
  end

  it "titles an event after its type when the title is left blank", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-18T09:00")
    fill_datetime("end_time_field", "2027-03-18T10:00")
    select "Other", from: "event_type_select"
    click_button "Save Draft"

    expect_flash("Event created successfully.")
    expect(Event.where(event_type: "other").pluck(:title)).to eq(["Other"])
  end

  it "clears a title that ends with 'for' and the names of the staff", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-18T09:00")
    fill_datetime("end_time_field", "2027-03-18T10:00")
    select "Other", from: "event_type_select"
    find("#title", visible: :all).execute_script("this.value = 'Soldering for Wanda Worker, Ada Admin'")
    click_button "Save Draft"

    expect_flash("Event created successfully.")
    expect(Event.where(event_type: "other").pluck(:title)).to eq(["Other"])
  end

  it "keeps a title that only partly matches the staff names", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-18T09:00")
    fill_datetime("end_time_field", "2027-03-18T10:00")
    select "Other", from: "event_type_select"
    find("#title", visible: :all).execute_script("this.value = 'Soldering for Wanda'")
    click_button "Save Draft"

    expect_flash("Event created successfully.")
    expect(Event.where(event_type: "other").pluck(:title)).to eq(["Soldering for Wanda"])
  end

  it "refuses to save while the end is not after the start, and recovers when it is fixed", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:00")
    fill_datetime("end_time_field", "2027-03-17T09:00")

    expect(page).to have_css("#time_error:not(.d-none)")
    expect(page).to have_css("#save_button[disabled].disabled")

    fill_datetime("end_time_field", "2027-03-17T11:00")

    expect(page).to have_css("#time_error.d-none", visible: :all)
    expect(page).to have_no_css("#save_button[disabled]")
  end

  it "turns all-day into midnight-to-midnight and back into a one-hour slot", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:30")
    check "all_day_checkbox"

    expect(field_value("start_time_field")).to eq("2027-03-17T00:00")
    expect(field_value("end_time_field")).to eq("2027-03-18T00:00")
    expect(page).to have_field("end_time_field", disabled: true)

    uncheck "all_day_checkbox"

    expect(page).to have_field("end_time_field", disabled: false)
    expect(field_value("start_time_field")).to eq("2027-03-17T00:00")
    expect(field_value("end_time_field")).to eq("2027-03-17T01:00")
  end

  it "does not send the end time of an all-day event (the field is disabled)", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:30")
    check "all_day_checkbox"
    select "Other", from: "event_type_select"
    click_button "Save Draft"

    expect_flash("Event created successfully.")
    event = Event.find_by!(event_type: "other")
    expect(event.start_time).to eq(toronto_utc("2027-03-17T00:00"))
    expect(event.end_time).to eq(toronto_utc("2027-03-18T00:00"))
  end

  it "shows the training fields only for the training type", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal

    expect(page).to have_css("#training-fields", visible: :hidden)
    select "Training", from: "event_type_select"
    expect(page).to have_css("#training-fields", visible: :visible)
    expect(page).to have_field("training_select")
    select "Meeting", from: "event_type_select"
    expect(page).to have_css("#training-fields", visible: :hidden)
  end

  it "reveals the day checkboxes for a weekly repeat and ticks the weekday of the start", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:00")
    fill_datetime("end_time_field", "2027-03-17T11:00")

    expect(page).to have_css("#recurrence_options", visible: :hidden)
    select "Weekly", from: "recurrence_frequency"

    expect(page).to have_css("#recurrence_options", visible: :visible)
    expect(page).to have_css("#weekly_options", visible: :visible)
    expect(page).to have_checked_field("day_WE")
    expect(page).to have_unchecked_field("day_MO")

    select "Daily", from: "recurrence_frequency"
    expect(page).to have_css("#weekly_options", visible: :hidden)
    expect(page).to have_css("#recurrence_options", visible: :visible)

    select "Does not repeat", from: "recurrence_frequency"
    expect(page).to have_css("#recurrence_options", visible: :hidden)
  end

  it "warns when no weekday is ticked and clears the warning when one is", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:00")
    fill_datetime("end_time_field", "2027-03-17T11:00")
    select "Weekly", from: "recurrence_frequency"

    uncheck "day_WE"
    expect(page).to have_css("#day_freq_error:not(.d-none)")
    check "day_MO"
    expect(page).to have_css("#day_freq_error.d-none", visible: :all)
  end

  it "saves a weekly series on the ticked days", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:00")
    fill_datetime("end_time_field", "2027-03-17T11:00")
    select "Shift", from: "event_type_select"
    select "Weekly", from: "recurrence_frequency"
    check "day_FR"
    click_button "Save Draft"

    expect_flash("Event created successfully.")
    event = Event.find_by!(event_type: "shift")
    expect(event.recurrence_rule).to start_with("DTSTART;TZID=America/Toronto:20270317T100000\nRRULE:FREQ=WEEKLY")
    expect(event.recurrence_rule).to match(/BYDAY=(WE,FR|FR,WE)/)
    expect(event.recurrence_rule).not_to include("UNTIL")
  end

  it "saves an end date for a daily series as the end of that day", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:00")
    fill_datetime("end_time_field", "2027-03-17T11:00")
    select "Other", from: "event_type_select"
    select "Daily", from: "recurrence_frequency"
    find("#recurrence_until").set(Date.new(2027, 3, 25))
    click_button "Save Draft"

    expect_flash("Event created successfully.")
    rule = Event.find_by!(event_type: "other").recurrence_rule
    expect(rule).to include("FREQ=DAILY")
    until_time = Time.strptime(rule[/UNTIL=(\d{8}T\d{6}Z)/, 1], "%Y%m%dT%H%M%SZ").utc
    expect(until_time).to eq(toronto_utc("2027-03-25T23:59:59"))
  end

  describe "with the browser clock in Tokyo", browser_zone: "Asia/Tokyo" do
    it "saves the typed times and the end date in Toronto time", js: true, skip_bullet: true do
      open_admin_calendar
      open_add_modal
      fill_datetime("start_time_field", "2027-03-17T10:00")
      fill_datetime("end_time_field", "2027-03-17T11:00")
      select "Other", from: "event_type_select"
      select "Daily", from: "recurrence_frequency"
      find("#recurrence_until").set(Date.new(2027, 3, 25))
      click_button "Save Draft"

      expect_flash("Event created successfully.")
      event = Event.find_by!(event_type: "other")
      expect(event.start_time).to eq(Time.zone.local(2027, 3, 17, 10))
      expect(event.end_time).to eq(Time.zone.local(2027, 3, 17, 11))
      expect(event.recurrence_rule).to include("UNTIL=20270326T035959Z")
      expect(event.recurrence_rule).to start_with("DTSTART;TZID=America/Toronto:20270317T100000\n")
    end
  end

  it "shows a new draft with a pencil mark after saving", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T14:00")
    fill_datetime("end_time_field", "2027-03-17T15:00")
    select "Meeting", from: "event_type_select"
    click_button "Save Draft"

    expect_flash("Event created successfully.")
    expect(page).to have_css(".fc-timegrid-event", text: "✎ Meeting", visible: :all)
  end

  it "keeps the dialog open with what was typed and the alert when the server refuses the save", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:00")
    fill_datetime("end_time_field", "2027-03-17T11:00")
    select "Meeting", from: "event_type_select"
    open_custom_values
    fill_in "title", with: "Planning chat"
    select "Weekly", from: "recurrence_frequency"
    uncheck "day_WE"
    click_button "Save Draft"

    expect(page).to have_css("#eventModal.show #calendar_dialog_alert", text: "Failed to create event")
    expect(page).to have_no_css("#flash", text: "Failed to create event")
    expect(find("#title", visible: :all).value).to eq("Planning chat")
    expect(field_value("start_time_field")).to eq("2027-03-17T10:00")
    expect(page).to have_select("recurrence_frequency", selected: "Weekly")
    expect(page.evaluate_script("window.sameDocument")).to be(true)
    expect(Event.count).to eq(0)

    check "day_WE"
    click_button "Save Draft"

    expect_flash("Event created successfully.")
    expect_saved_in_place
    expect(Event.find_by!(title: "Planning chat").recurrence_rule).to include("BYDAY=WE")
  end

  it "asks before closing the modal and keeps it open when the answer is no", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:00")

    dismiss_confirm_click "Cancel", "Are you sure you want to exit? All changes will be lost."

    expect(page).to have_css("#eventModal[data-shown='true']")
    expect(field_value("start_time_field")).to eq("2027-03-17T10:00")
  end

  it "resets the form and its recurrence options after the modal closes", js: true, skip_bullet: true do
    open_admin_calendar
    open_add_modal
    fill_datetime("start_time_field", "2027-03-17T10:00")
    fill_datetime("end_time_field", "2027-03-17T11:00")
    select "Weekly", from: "recurrence_frequency"
    check "all_day_checkbox"

    accept_confirm_click "Cancel"
    confirm_modal_hidden

    expect(page).to have_css("#recurrence_options", visible: :hidden)
    expect(page).to have_css("#weekly_options", visible: :hidden)
    expect(page).to have_select("recurrence_frequency", selected: "Does not repeat", visible: :all)
    expect(page).to have_unchecked_field("all_day_checkbox", visible: :all)
    expect(Event.count).to eq(0)
  end

  describe "staff unavailable at the chosen time", browser_zone: "America/Toronto" do
    let(:slot_start) { "2027-03-17T17:30" }
    let(:slot_end) { "2027-03-17T18:00" }

    # The server ranks the staff for the modal's Toronto wall-clock times. The page is
    # loaded first and loaded again afterwards.
    def unavailability_around_slot(rule_for: nil)
      log_in_as(admin, to: root_path)
      from = toronto_utc(slot_start) - 1.hour
      to = toronto_utc(slot_end) + 1.hour
      attrs = { user: worker, title: "Class", start_time: from, end_time: to }
      if rule_for
        day = %w[SU MO TU WE TH FR SA][(from - 7.days).wday]
        attrs[:start_time] = from - 7.days
        attrs[:end_time] = to - 7.days
        attrs[:recurrence_rule] = "DTSTART:#{(from - 7.days).strftime('%Y%m%dT%H%M%SZ')}\nRRULE:#{rule_for.sub("<day>", day)}"
      end
      create(:staff_unavailability, **attrs)
    end

    # The calendar draws itself and scrolls the page to it as it starts, so
    # "+ Add Event" is clicked only once the calendar is drawn and the modal is
    # ready: a click aimed before that scroll lands below the button.
    def open_add_modal_on_week
      show_week_of_march_14("fullCalendarDefaultDateAdmin", admin_calendar_index_path)
      expect(page).to have_css("#calendar .fc-toolbar-title", text: "Mar 14 – 20, 2027")
      wait_for_admin_calendar_scripts
      open_add_modal
    end

    def start_modal_with_slot
      open_add_modal_on_week
      fill_slot(slot_start, slot_end)
    end

    # The times are applied when the end field loses focus (its change event).
    def fill_slot(start, finish)
      fill_datetime("start_time_field", start)
      fill_datetime("end_time_field", finish)
      find_by_id("end_time_field").send_keys(:tab)
    end

    # The list is read once it shows the server's answer for the slot, and for the
    # recurrence rule when one is expected (an earlier answer, such as the one for the
    # times the modal opens with, does not count).
    def staff_options(start = slot_start, finish = slot_end, rule: nil)
      wait_until("expected: ranked_for?(start, finish, rule)") { ranked_for?(start, finish, rule) }
      find("#staff_select + .ts-wrapper .ts-control").click
      # Opening the list draws it again; an option replaced while it is read is read anew.
      page.document.synchronize { page.all(".ts-dropdown .option", minimum: 2).map(&:text) }
    end

    def ranked_for?(start, finish, rule)
      asked = Rack::Utils.parse_query(find_by_id("staff_select", visible: :all)["data-ranked"].to_s)
      asked["start"] == toronto_utc(start).iso8601(3) && asked["end"] == toronto_utc(finish).iso8601(3) &&
        (rule ? asked["recurrence_rule"].to_s.include?(rule) : asked["recurrence_rule"].blank?)
    end

    it "marks a staff member whose one-off unavailability overlaps the slot and lists them after the free ones", js: true, skip_bullet: true do
      unavailability_around_slot
      start_modal_with_slot

      options = staff_options
      expect(options.first).to include("Ada Admin")
      expect(options.first).not_to include("Unavailable")
      expect(options.last).to include("Wanda Worker")
      expect(options.last).to include("(Unavailable")
    end

    it "marks nobody when the slot is clear of the unavailability", js: true, skip_bullet: true do
      unavailability_around_slot
      open_add_modal_on_week
      fill_slot("2027-03-19T09:00", "2027-03-19T10:00")

      expect(staff_options("2027-03-19T09:00", "2027-03-19T10:00").join).not_to include("Unavailable")
    end

    it "marks a staff member with a repeating unavailability for a one-off slot on one of its days", js: true, skip_bullet: true do
      unavailability_around_slot(rule_for: "FREQ=WEEKLY;BYDAY=<day>")
      start_modal_with_slot

      expect(staff_options.last).to include("(Unavailable")
    end

    it "marks a staff member for a repeating slot that meets their one-off unavailability", js: true, skip_bullet: true do
      unavailability_around_slot
      start_modal_with_slot
      select "Daily", from: "recurrence_frequency"

      expect(staff_options(rule: "FREQ=DAILY").last).to include("(Unavailable")
    end

    # Two repeating rules are compared over the four weeks after the slot.
    it "marks a staff member when two repeating rules meet within four weeks of the slot", js: true, skip_bullet: true do
      unavailability_around_slot(rule_for: "FREQ=WEEKLY;BYDAY=<day>")
      start_modal_with_slot
      select "Daily", from: "recurrence_frequency"

      expect(staff_options(rule: "FREQ=DAILY").last).to include("(Unavailable")
    end
  end
end
