# frozen_string_literal: true

require "rails_helper"

# What a person sees of repeating events on the admin calendar: where each occurrence is drawn, what the staff hours
# add up to, and what the dialog holds and sends when it is opened on a repeated day. Nothing here depends on how the
# feed sends a series.
RSpec.describe "Admin calendar: repeating events", type: :system, browser_zone: "America/Toronto" do
  include ActiveSupport::Testing::TimeHelpers

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let!(:yara) { create(:user, :staff, name: "Yara Yellow", space_id: space.id) }
  let!(:gus) { create(:user, :staff, name: "Gus Green", space_id: space.id) }
  let!(:dana) { create(:user, :staff, name: "Dana Dark", space_id: space.id) }
  let(:eastern) { Time.zone }

  before do
    create(:staff_space, user: admin, space: space)
    [[yara, "#ffd700"], [gus, "#90ee90"], [dana, "#1b1464"]].each do |user, color|
      create(:staff_space, user: user, space: space, color: color)
    end
  end

  around { |example| travel_to(Time.zone.local(2027, 4, 13, 12)) { example.run } }

  def at(month, day, hour = 0) = eastern.local(2027, month, day, hour)

  def stamp(time) = time.utc.strftime("%Y%m%dT%H%M%SZ")

  def series(title, starts, ends, rule, **attrs)
    who = attrs.delete(:who) || []
    create(:event, { space: space, title: title, event_type: "other", draft: false, start_time: starts, end_time: ends,
                     recurrence_rule: "DTSTART:#{stamp(starts)}\nRRULE:#{rule}" }.merge(attrs)).tap do |event|
      who.each { |user| create(:event_assignment, event: event, user: user) }
    end
  end

  # The week of Sunday 2027-04-11, with series that began before it.
  def create_week
    create_weekday_series
    create_cut_series
    create_other_series
  end

  def create_weekday_series
    series("Several days", at(3, 1, 9), at(3, 1, 10), "FREQ=WEEKLY;BYDAY=MO,WE,FR", who: [yara, gus])
    series("Counted", at(4, 1, 13), at(4, 1, 14), "FREQ=WEEKLY;BYDAY=TH;COUNT=3", who: [dana])
  end

  # Series with a day taken out or an end.
  def create_cut_series
    cut = series("Daily cut", at(3, 1, 11), at(3, 1, 12), "FREQ=DAILY;UNTIL=20270417T035959Z")
    leave_out(cut, at(4, 13, 11))
    leave_out(series("Moved", at(3, 2, 15), at(3, 2, 16), "FREQ=WEEKLY;BYDAY=TU"), at(4, 13, 15))
    create_moved_day
    series("Over", at(3, 1, 17), at(3, 1, 18), "FREQ=DAILY;UNTIL=20270401T035959Z")
  end

  # The day of "Moved" that was taken out, as the one-off that replaces it.
  def create_moved_day
    create(:event, space: space, title: "Moved", event_type: "other", draft: false,
                   start_time: at(4, 14, 15), end_time: at(4, 14, 16))
  end

  def create_other_series
    series("All day", at(4, 12), at(4, 13), "FREQ=DAILY;COUNT=3", who: [dana])
    series("Overnight", at(3, 6, 21), at(3, 7, 9), "FREQ=WEEKLY;BYDAY=SA", who: [gus])
    series("Draft series", at(3, 4, 16), at(3, 4, 17), "FREQ=WEEKLY;BYDAY=TH", event_type: "meeting", draft: true)
  end

  def leave_out(event, start)
    event.update!(recurrence_rule: "#{event.recurrence_rule}\nEXDATE:#{stamp(start)}")
  end

  def open_admin_calendar(date: "2027-04-13", query: "", drawn: "Several days")
    log_in_as(admin, to: "#{admin_calendar_index_path(date: date)}#{query}")
    wait_for_admin_calendar_scripts
    expect(page).to have_css("#calendar .fc-event", text: drawn, visible: :all) if drawn
  end

  # Every event element of the grid as [date of its column or day cell, time shown, title shown], sorted.
  def drawn_events
    page.evaluate_script(<<~JS)
      [...document.querySelectorAll("#calendar .fc-timegrid-col[data-date], #calendar .fc-daygrid-day[data-date]")]
        .flatMap((cell) => [...cell.querySelectorAll(".fc-event")].map((event) => [
          cell.dataset.date,
          event.querySelector(".fc-event-time")?.textContent ?? "",
          event.querySelector(".fc-event-title")?.textContent ?? "",
        ]))
        .sort()
    JS
  end

  def open_occurrence(date, title)
    find(".fc-timegrid-col[data-date='#{date}'] .fc-timegrid-event", text: title).click
    expect(page).to have_css("#eventModal[data-shown='true']")
  end

  def sent_occurrence_starts
    fields = "#eventModal .occurrence_start, #eventModal .delete_start_date"
    page.evaluate_script("[...document.querySelectorAll('#{fields}')].map((field) => field.value)")
        .map { |value| Time.iso8601(value) }.uniq
  end

  def repeat_fields
    { frequency: find("#recurrence_frequency", visible: :all).value,
      days: page.evaluate_script("[...document.querySelectorAll('.dayCheckbox:checked')].map((box) => box.value)"),
      until: field_value("recurrence_until"), rule: field_value("recurrence_rule_field"),
      times: [field_value("start_time_field"), field_value("end_time_field")] }
  end

  def hours_of(user) = find(".user-hours[data-user-id='#{user.id}']", visible: :all).text(:all)

  let(:week_events) do
    [
      ["2027-04-11", "7:00 - 9:00", "Overnight"],
      ["2027-04-11", "11:00 - 12:00", "Daily cut"],
      ["2027-04-12", "", "All day"],
      ["2027-04-12", "11:00 - 12:00", "Daily cut"],
      ["2027-04-12", "9:00 - 10:00", "Several days"],
      ["2027-04-13", "", "All day"],
      ["2027-04-14", "", "All day"],
      ["2027-04-14", "11:00 - 12:00", "Daily cut"],
      ["2027-04-14", "3:00 - 4:00", "Moved"],
      ["2027-04-14", "9:00 - 10:00", "Several days"],
      ["2027-04-15", "1:00 - 2:00", "Counted"],
      ["2027-04-15", "11:00 - 12:00", "Daily cut"],
      ["2027-04-15", "4:00 - 5:00", "✎ Draft series"],
      ["2027-04-16", "11:00 - 12:00", "Daily cut"],
      ["2027-04-16", "9:00 - 10:00", "Several days"],
      ["2027-04-17", "9:00 - 10:00", "Overnight"]
    ]
  end

  it "draws each occurrence of the week on its day at its time", js: true, skip_bullet: true do
    create_week
    open_admin_calendar

    expect(drawn_events).to eq(week_events.sort)
  end

  it "draws the month's occurrences on their days", js: true, skip_bullet: true do
    create_week
    open_admin_calendar(query: "&view=month")

    dates = drawn_events.group_by(&:last).transform_values { |rows| rows.map { |row| row.first[5..] } }
    expect(dates.fetch("Counted")).to eq(%w[04-01 04-08 04-15])
    expect(dates.fetch("All day")).to eq(%w[04-12 04-13 04-14])
    expect(dates.fetch("✎ Draft series")).to eq(%w[04-01 04-08 04-15 04-22 04-29 05-06])
    expect(dates.fetch("Over")).to eq(%w[03-28 03-29 03-30 03-31])
    expect(dates.fetch("Moved")).to eq(%w[03-30 04-06 04-14 04-20 04-27 05-04])
    expect(dates.fetch("Daily cut").size).to eq(19)
    expect(dates.fetch("Daily cut")).not_to include("04-13", "04-17")
  end

  it "adds up each staff member's hours in the week", js: true, skip_bullet: true do
    create_week
    open_admin_calendar

    # Gus's overnight occurrences both reach outside the week, so neither counts.
    expect([yara, gus, dana, admin].map { |user| hours_of(user) }).to eq(["3 hrs", "3 hrs", "73 hrs", "0 hrs"])
  end

  it "counts two hours for a series from 01:30 to 02:30 on the night the clocks go back", js: true, skip_bullet: true do
    start = eastern.local(2027, 10, 31, 1, 30)
    series("Night watch", start, start + 1.hour, "FREQ=WEEKLY;BYDAY=SU", who: [dana])
    open_admin_calendar(date: "2027-11-09", drawn: nil)

    expect(page).to have_css(".user-hours[data-user-id='#{dana.id}']", exact_text: "2 hrs")
  end

  # Weekly series from before the change, over the hours it takes or adds.
  def create_night_series
    { yara => [1, 30, 1], gus => [2, 30, 1], dana => [0, 0, 8] }.each do |user, (hour, minute, length)|
      start = eastern.local(2027, 2, 28, hour, minute)
      series("Night of #{user.name}", start, start + length.hours, "FREQ=WEEKLY;BYDAY=SU", who: [user])
    end
  end

  def expect_hours(hours_by_user)
    hours_by_user.each do |user, hours|
      expect(page).to have_css(".user-hours[data-user-id='#{user.id}']", exact_text: hours)
    end
  end

  # The series are 1:30 to 2:30, 2:30 to 3:30 and midnight to 8:00: they keep those clock times, and the hours that
  # pass between them count. 2:30 is skipped in March, where that series keeps its hour.
  { "2027-03-16" => ["1 hrs", "1 hrs", "7 hrs"], "2027-11-09" => ["2 hrs", "1 hrs", "9 hrs"] }.each do |date, hours|
    it "counts the hours of a series' clock times in the week of #{date}", js: true, skip_bullet: true do
      create_night_series
      open_admin_calendar(date: date, drawn: nil)

      expect_hours([yara, gus, dana].zip(hours).to_h)
    end
  end

  # From 1:00 to 4:00 on each of the two nights, two hours pass in March and four in November.
  { "2027-03-16" => "2 hrs", "2027-11-09" => "4 hrs" }.each do |date, hours|
    it "counts the hours that really pass in a one-off in the week of #{date}", js: true, skip_bullet: true do
      [[3, 14], [11, 7]].each do |month, day|
        once = create(:event, space: space, title: "Once", event_type: "other", draft: false,
                              start_time: at(month, day, 1), end_time: at(month, day, 4))
        create(:event_assignment, event: once, user: admin)
      end
      open_admin_calendar(date: date, drawn: nil)

      expect_hours(admin => hours)
    end
  end

  it "draws a series whose repeat cannot be read once, at its own start", js: true, skip_bullet: true do
    series("Unread", at(4, 14, 10), at(4, 14, 11), "FREQ=DAILY").update_column(:recurrence_rule, "RRULE:FREQ=NOPE")
    open_admin_calendar(drawn: "Unread")

    expect(drawn_events).to eq([["2027-04-14", "10:00 - 11:00", "Unread"]])
  end

  describe "the dialog opened on a series whose repeat cannot be read" do
    let!(:unread) do
      event = series("Unread", at(4, 14, 10), at(4, 14, 11), "FREQ=DAILY")
      event.tap { |stored| stored.update_column(:recurrence_rule, "RRULE:FREQ=NOPE") }
    end

    before do
      open_admin_calendar(drawn: "Unread")
      open_occurrence("2027-04-14", "Unread")
      click_button "Delete"
    end

    it "deletes it whole with 'All events'", js: true, skip_bullet: true do
      click_button "All events"

      expect(page).to have_no_css(".fc-event", text: "Unread")
      expect(Event).not_to exist(unread.id)
    end

    it "answers 'This event' with an alert and keeps it", js: true, skip_bullet: true do
      expect(page).to have_no_button("This and following events")
      click_button "This event"

      expect(page).to have_text("Recurrence rule #{RecurrenceRuleValidator::UNPARSEABLE}")
      expect(Event.find(unread.id).recurrence_rule).to eq("RRULE:FREQ=NOPE")
    end
  end

  # The same Sunday series before and after each clock change keeps its clock time.
  changes = { "forward" => ["2027-03-16", "2027-03-14"], "back" => ["2027-11-09", "2027-11-07"] }
  changes.each do |name, (shown, change_day)|
    it "draws a 10:00 series at 10:00 in the week the clocks go #{name}", js: true, skip_bullet: true do
      series("Sunday lab", at(3, 7, 10), at(3, 7, 11), "FREQ=WEEKLY;BYDAY=SU")
      open_admin_calendar(date: shown, drawn: "Sunday lab")

      expect(drawn_events).to eq([[change_day, "10:00 - 11:00", "Sunday lab"]])
      open_occurrence(change_day, "Sunday lab")
      expect(sent_occurrence_starts).to eq([eastern.parse("#{change_day} 10:00")])
    end
  end

  describe "the dialog opened on a repeated day" do
    before do
      create_week
      open_admin_calendar
    end

    it "shows the weekdays of a weekly series and sends that day's start", js: true, skip_bullet: true do
      open_occurrence("2027-04-14", "Several days")

      expect(repeat_fields).to eq(frequency: "WEEKLY", days: %w[MO WE FR], until: "",
                                  rule: "DTSTART;TZID=America/Toronto:20270414T090000\n" \
                                        "RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR",
                                  times: %w[2027-04-14T09:00 2027-04-14T10:00])
      expect(sent_occurrence_starts).to eq([at(4, 14, 9)])
      expect(page).to have_css("#delete_all_form, #delete_following_form", count: 2, visible: :all)
    end

    it "shows the end date of a series that ends on a date", js: true, skip_bullet: true do
      open_occurrence("2027-04-15", "Daily cut")

      expect(repeat_fields).to include(frequency: "DAILY", days: [], until: "2027-04-16",
                                       times: %w[2027-04-15T11:00 2027-04-15T12:00])
      expect(sent_occurrence_starts).to eq([at(4, 15, 11)])
    end

    it "shows no end date for a series that ends by count", js: true, skip_bullet: true do
      open_occurrence("2027-04-15", "Counted")

      expect(repeat_fields).to include(frequency: "WEEKLY", days: %w[TH], until: "")
    end

    it "sends the Saturday an overnight occurrence starts on, from either of its days", js: true, skip_bullet: true do
      open_occurrence("2027-04-11", "Overnight")

      expect(repeat_fields).to include(times: %w[2027-04-10T21:00 2027-04-11T09:00])
      expect(sent_occurrence_starts).to eq([at(4, 10, 21)])
    end

    it "deletes only that occurrence with 'This event'", js: true, skip_bullet: true do
      open_occurrence("2027-04-11", "Overnight")
      click_button "Delete"
      click_button "This event"

      expect(page).to have_no_css(".fc-timegrid-col[data-date='2027-04-11'] .fc-timegrid-event", text: "Overnight")
      expect(page).to have_css(".fc-timegrid-col[data-date='2027-04-17'] .fc-timegrid-event", text: "Overnight")
      expect(Event.find_by!(title: "Overnight").recurrence_rule).to end_with("\nEXDATE:20270411T010000Z")
    end

    it "replaces only that occurrence with 'update this event'", js: true, skip_bullet: true do
      open_occurrence("2027-04-16", "Several days")
      open_custom_values
      fill_in "title", with: "Once only"
      find("#update_dropdown > button").click
      click_button "Update"

      expect_saved_in_place
      expect(page).to have_css(".fc-timegrid-col[data-date='2027-04-16'] .fc-timegrid-event", text: "Once only")
      expect(page).to have_no_css(".fc-timegrid-col[data-date='2027-04-16'] .fc-timegrid-event", text: "Several days")
      expect(Event.find_by!(title: "Several days").recurrence_rule).to end_with("\nEXDATE:20270416T130000Z")
      expect(Event.find_by!(title: "Once only").start_time).to eq(at(4, 16, 9))
    end

    it "renames every occurrence with 'Update all events'", js: true, skip_bullet: true do
      open_occurrence("2027-04-16", "Several days")
      open_custom_values
      fill_in "title", with: "Renamed days"
      find("#update_dropdown > button").click
      choose "update_all"
      click_button "Update"

      expect_saved_in_place
      expect(page).to have_css(".fc-timegrid-event", text: "Renamed days", count: 3)
      renamed = Event.find_by!(title: "Renamed days")
      expect([renamed.start_time, renamed.end_time]).to eq([at(3, 1, 9), at(3, 1, 10)])
    end
  end

  describe "'Update all events' from a page opened before the series was cut" do
    it "keeps the cut", js: true, skip_bullet: true do
      weekly = series("Weekly", at(4, 13, 9), at(4, 13, 10), "FREQ=WEEKLY;BYDAY=TU", who: [yara])
      open_admin_calendar(drawn: "Weekly")
      find("#calendar .fc-timegrid-event", text: "Weekly", visible: :all).click
      expect(page).to have_css("#eventModal[data-shown='true']")
      leave_out(weekly, at(4, 20, 9))
      cut = weekly.reload.recurrence_rule

      open_custom_values
      fill_in "title", with: "Renamed"
      find("#update_dropdown > button").click
      choose "update_all"
      click_button "Update"

      expect_saved_in_place
      expect(weekly.reload).to have_attributes(title: "Renamed", recurrence_rule: cut)
    end
  end

  describe "the drafts menu with a repeating draft" do
    before do
      series("Draft series", at(4, 12, 10), at(4, 12, 11), "FREQ=DAILY;COUNT=4", event_type: "meeting", draft: true)
      create(:event, space: space, title: "Live", event_type: "other", draft: false,
                     start_time: at(4, 12, 13), end_time: at(4, 12, 14))
    end

    def expect_question(text)
      find("#publish_drafts_button").click
      expect(page).to have_css("#publish_drafts_button ~ .dropdown-menu.show [data-question]", exact_text: text)
    end

    it "counts the series once", js: true, skip_bullet: true do
      open_admin_calendar(drawn: "Live")
      expect(page).to have_css(".fc-event", text: "Draft series", count: 4)

      expect_question("Publish 1 draft?")
    end

    it "counts the series once as not on screen when it is filtered out", js: true, skip_bullet: true do
      open_admin_calendar(query: "&hidden_events=meeting", drawn: "Live")

      expect_question("Publish 1 draft? 1 draft is not on screen and is included.")
    end
  end

  describe "a repeat that ends before it starts" do
    it "says so at the end date, holds Save back, and saves once the date is right", js: true, skip_bullet: true do
      open_admin_calendar(drawn: nil)
      click_button "+ Add Event"
      expect(page).to have_css("#eventModal[data-shown='true']")
      fill_datetime("start_time_field", "2027-04-13T09:00")
      fill_datetime("end_time_field", "2027-04-13T10:00")
      select "Meeting", from: "event_type_select"
      select "Daily", from: "Repeats"

      find_field("Ends (Leave blank for never)").set(Date.new(2027, 4, 12))

      expect(page).to have_css("#until_error", text: "\"Ends\" is before the start.")
      expect(page).to have_button("Save Draft", disabled: true)

      find("#recurrence_until").set(Date.new(2027, 4, 13))
      expect(page).to have_no_css("#until_error")
      click_button "Save Draft"
      expect_flash("Event created successfully.")
      expect(Event.sole.recurrence_rule).to include("UNTIL=20270414T035959Z")
    end
  end

  describe "an entry opened as a single one, made a series before it was saved" do
    it "refuses the save and leaves the series as it is", js: true, skip_bullet: true do
      once = create(:event, space: space, title: "Once", event_type: "other", draft: false,
                            start_time: at(4, 13, 9), end_time: at(4, 13, 10))
      open_admin_calendar(drawn: "Once")
      find("#calendar .fc-timegrid-event", text: "Once", visible: :all).click
      expect(page).to have_css("#eventModal[data-shown='true']")
      rule = "DTSTART:#{stamp(once.start_time)}\nRRULE:FREQ=WEEKLY;BYDAY=TU"
      once.update!(recurrence_rule: rule)

      within("#eventModal") { click_button "Update" }

      expect(page).to have_css("#calendar_dialog_alert .alert-danger", text: I18n.t("calendar_dialog.entry_changed"))
      expect(Event.sole).to have_attributes(recurrence_rule: rule, draft: false)
    end
  end

  # The refusal takes room above the fields: the click that follows must still reach Save.
  describe "the first press on Save after a refusal" do
    it "saves", js: true, skip_bullet: true do
      once = create(:event, space: space, title: "Once", event_type: "other",
                            start_time: at(4, 13, 9), end_time: at(4, 13, 10))
      open_admin_calendar(drawn: "Once")
      find("#calendar .fc-timegrid-event", text: "Once", visible: :all).click
      expect(page).to have_css("#eventModal[data-shown='true']")
      once.update_columns(start_time: at(4, 13, 11), end_time: at(4, 13, 12))
      within("#eventModal") { click_button "Update" }
      expect(page).to have_css("#calendar_dialog_alert .alert-danger")
      once.update_columns(start_time: at(4, 13, 9), end_time: at(4, 13, 10))
      within("#eventModal") { click_button "Custom Values (Optional)" }
      expect(page).to have_css("#customFieldsCollapse.show")

      # typed without clearing the field, so that it changes only when the field is left
      find("#title").send_keys(" more")
      within("#eventModal") { click_button "Update" }

      expect_flash("Event updated successfully.")
      expect(once.reload.title).to eq("Once more")
    end
  end

  # Both clicks of a double press land where Update was: nothing may move it in between.
  describe "a double press on Update after a refusal" do
    [PhoneCheck::WIDTH, 1280].each do |width|
      it "saves once and asks nothing at #{width} pixels", js: true, skip_bullet: true do
        once = create(:event, space: space, title: "Once", event_type: "other",
                              start_time: at(4, 13, 9), end_time: at(4, 13, 10))
        open_admin_calendar(drawn: "Once")
        find("#calendar .fc-timegrid-event", text: "Once", visible: :all).click
        expect(page).to have_css("#eventModal[data-shown='true']")
        desktop = page.current_window.size
        begin
          resize_to_width(width)
          once.update_columns(start_time: at(4, 13, 11), end_time: at(4, 13, 12))
          within("#eventModal") { click_button "Update" }
          expect(page).to have_css("#calendar_dialog_alert .alert-danger")
          once.update_columns(start_time: at(4, 13, 9), end_time: at(4, 13, 10))

          asked, saves = double_press(find("#eventModal #save_button"), "#eventModal")

          expect([asked, saves]).to eq([0, 1])
        ensure
          page.current_window.resize_to(*desktop)
        end
      end
    end
  end

  describe "a second press on Save Draft while the saved dialog fades" do
    it "sends nothing", js: true, skip_bullet: true do
      open_admin_calendar(drawn: nil)
      click_button "+ Add Event"
      expect(page).to have_css("#eventModal[data-shown='true']")
      fill_datetime("start_time_field", "2027-04-13T09:00")
      fill_datetime("end_time_field", "2027-04-13T10:00")
      select "Meeting", from: "event_type_select"

      sent = press_again_while_closing(find("#eventModal #save_button"), "#eventModal")

      expect([sent, Event.count]).to eq([1, 1])
    end
  end

  describe "a second press on Save Draft before the answer is drawn" do
    it "sends nothing", js: true, skip_bullet: true do
      open_admin_calendar(drawn: nil)
      click_button "+ Add Event"
      expect(page).to have_css("#eventModal[data-shown='true']")
      fill_datetime("start_time_field", "2027-04-13T09:00")
      fill_datetime("end_time_field", "2027-04-13T10:00")
      select "Meeting", from: "event_type_select"

      sent = press_again_before_the_answer_is_drawn(find("#eventModal #save_button"), "#eventModal")

      expect([sent, Event.count]).to eq([1, 1])
    end
  end

  describe "a repeat that is typed" do
    it "is not called wrong before its year is whole", js: true, skip_bullet: true do
      open_admin_calendar(drawn: nil)
      click_button "+ Add Event"
      expect(page).to have_css("#eventModal[data-shown='true']")
      fill_datetime("start_time_field", "2027-04-13T09:00")
      fill_datetime("end_time_field", "2027-04-13T10:00")
      select "Daily", from: "Repeats"
      ends = find("#recurrence_until")

      ends.send_keys("04", "20", "2")
      expect(ends.value).to start_with("0002")
      expect(page).to have_no_css("#until_error")
      ends.send_keys("0", "2", "7")

      expect(ends.value).to eq("2027-04-20")
      expect(page).to have_no_css("#until_error")
    end

    it "is called wrong once it is left with a two-digit year", js: true, skip_bullet: true do
      open_admin_calendar(drawn: nil)
      click_button "+ Add Event"
      expect(page).to have_css("#eventModal[data-shown='true']")
      fill_datetime("start_time_field", "2027-04-13T09:00")
      fill_datetime("end_time_field", "2027-04-13T10:00")
      select "Daily", from: "Repeats"
      ends = find("#recurrence_until")
      ends.send_keys("04", "20", "27")
      expect(ends.value).to eq("0027-04-20")

      find("#eventModal .modal-header").click

      expect(page).to have_css("#until_error", text: "\"Ends\" is before the start.")
      expect(page).to have_button("Save Draft", disabled: true)
    end
  end

  describe "an end of the series before the day opened" do
    it "is saved for all events", js: true, skip_bullet: true do
      weekly = series("Weekly", at(4, 6, 9), at(4, 6, 10), "FREQ=WEEKLY;BYDAY=TU")
      open_admin_calendar(drawn: "Weekly")
      find("#calendar .fc-timegrid-event", text: "Weekly", visible: :all).click
      expect(page).to have_css("#eventModal[data-shown='true']")

      find("#recurrence_until").set(Date.new(2027, 4, 7))
      find("#update_dropdown > button").click
      choose "update_all"
      click_button "Update"

      expect_flash("Event updated successfully.")
      expect(weekly.reload.recurrence_rule).to include("UNTIL=20270408T035959Z")
    end
  end

  describe "a day of a published series changed alone" do
    [PhoneCheck::WIDTH, 1280].each do |width|
      it "shows in the window that it is a draft now, at #{width} pixels", js: true, skip_bullet: true do
        series("Weekly", at(4, 13, 9), at(4, 13, 10), "FREQ=WEEKLY;BYDAY=TU")
        desktop = page.current_window.size
        begin
          resize_to_width(width)
          open_admin_calendar(drawn: "Weekly")
          find("#calendar .fc-timegrid-event", text: "Weekly", visible: :all).click
          expect(page).to have_css("#eventModal[data-shown='true']")
          find("#update_dropdown > button").click
          click_button "Update"

          expect(page).to have_css("#flash .alert", text: "is now a draft")
          expect(page).to have_no_css("#eventModal.show")
          wait_until("the message inside the window") do
            page.evaluate_script(<<~JS)
              (() => {
                const box = document.querySelector("#flash .alert").getBoundingClientRect();
                return box.top >= 0 && box.bottom <= window.innerHeight;
              })()
            JS
          end
        ensure
          page.current_window.resize_to(*desktop)
        end
      end
    end
  end

  describe "deleting from the first day on" do
    it "deletes the whole series and says so", js: true, skip_bullet: true do
      weekly = series("Weekly", at(4, 13, 9), at(4, 13, 10), "FREQ=WEEKLY;BYDAY=TU", who: [yara])
      open_admin_calendar(drawn: "Weekly")
      find("#calendar .fc-timegrid-event", text: "Weekly", visible: :all).click
      expect(page).to have_css("#eventModal[data-shown='true']")

      within("#eventModal") do
        click_button "Delete"
        click_button "This and following events"
      end

      expect_flash("Event series deleted.")
      expect(Event.exists?(weekly.id)).to be(false)
    end
  end

  describe "deleting from a page that is out of date" do
    it "says the day is gone and leaves the series as it is", js: true, skip_bullet: true do
      weekly = series("Weekly", at(4, 13, 9), at(4, 13, 10), "FREQ=WEEKLY;BYDAY=TU", who: [yara])
      open_admin_calendar(drawn: "Weekly")
      find("#calendar .fc-timegrid-event", text: "Weekly", visible: :all).click
      expect(page).to have_css("#eventModal[data-shown='true']")
      # somebody else takes the day out while the dialog is open
      leave_out(weekly, at(4, 13, 9))
      stored = weekly.reload.recurrence_rule

      within("#eventModal") do
        click_button "Delete"
        click_button "This event"
      end

      expect(page).to have_css("#calendar_dialog_alert",
                               text: "This page is no longer up to date, so nothing was changed.")
      expect(page).to have_css("#eventModal.show")
      expect(weekly.reload.recurrence_rule).to eq(stored)
    end
  end
end
