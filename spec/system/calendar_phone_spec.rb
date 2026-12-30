# frozen_string_literal: true

require "rails_helper"

# Below 768px the calendar pages show one day or a list of the week, under a head with the week's days
# (phone_calendar.ts, CalendarPhoneHeadComponent). The admin calendar does so in the new look only.
RSpec.describe "The admin calendar on a phone", type: :system, skip_bullet: true do
  include_context "with the new look of the admin calendar"
  include_context "with a phone to leave"

  let!(:yara) { staff_with("Yara Yellow", "#ffd700") }
  let!(:dana) { staff_with("Dana Dark", "#1b1464") }

  before do
    browser_today(today)
    shift("Build shift", 8, yara, hours: 3)
    shift("Team meeting", 10, yara, dana)
    shift("Laser training", 13, dana, hours: 2)
    later = create(:event, space: space, title: "Later shift", event_type: "shift", draft: false,
                           start_time: at(9, 17), end_time: at(10, 17))
    create(:event_assignment, event: later, user: yara)
    away(yara, 9, 12)
    away(dana, 10, 14, title: "Clinic")
  end

  def open_phone(width: 390, height: 844, **params)
    as_a_phone(width:, height:)
    open_calendar(**params)
    expect(page).to have_css(".calendar-phone-head")
  end

  # The browser's day: a Wednesday, weeks from the ones the examples show.
  def today = Date.new(2027, 1, 6)

  def heading_top(date) = find(".fc-list-day[data-date='#{date}']").evaluate_script("this.getBoundingClientRect().top")

  def at_the_top(date) = wait_until("#{date} is not at the top of the window") { heading_top(date).abs < 4 }

  def draft_on(day)
    create(:event, space: space, title: "Draft of #{day}", event_type: "shift", draft: true,
                   start_time: at(16, day), end_time: at(17, day))
  end

  # What is behind the filters button is pressed once it has finished opening.
  def open_filters
    find(".calendar-phone-filters").click
    expect(page).to have_css("#calendar_filters.collapse.show")
  end

  # The pointer that opened the menu rests on the page, and an event scrolled under it would leave its tooltip over the
  # menu. A phone has no resting pointer.
  def confirm_the_deletion
    page.driver.browser.action.move_to_location(0, 0).perform
    expect(page).to have_no_css(".tooltip")
    find("#delete_drafts_button ~ .dropdown-menu [type=submit]").click
  end

  def open_dialog_times
    expect(page).to have_css("#eventModal.show")
    [field_value("start_time_field"), field_value("end_time_field")]
  end

  def rows = all("#calendar .fc-list-event").map { |row| row.text.squish }

  [[390, 844], [360, 640]].each do |width, height|
    it "opens on today's day at #{width}x#{height}, with targets to press and no sideways scroll", js: true do
      as_a_phone(width:, height:)
      log_in_as(admin, to: admin_calendar_index_path)
      wait_for_admin_calendar_scripts

      expect(page).to have_css("#calendar .fc-timeGridDay-view .fc-timegrid-col[data-date='#{today}']")
      expect(shown_day).to eq(today.to_s)
      expect(head).to have_css("[data-date='#{today}'][data-today]", text: today.day.to_s)
      expect(head).to have_css(".calendar-phone-week button", count: 7)
      expect(head).to have_css(".calendar-phone-title", text: today.strftime("%B %Y"))
      expect(view_button("Day")["aria-pressed"]).to eq("true")
      expect(view_button("List")["aria-pressed"]).to eq("false")
      expect(page).to have_no_css("#calendar .fc-toolbar")
      expect(page).to have_no_css("#addEventButton")
      targets = page.all(".calendar-phone-head button, .calendar-phone-filters")
      heights = targets.map { |target| target.evaluate_script("this.offsetHeight") }
      expect(heights.size).to eq(14)
      expect(heights.min).to be >= 44
      expect(past_the_window).to eq([])
      # one line: the month, its arrows and the button
      expect(head.find(".calendar-phone-top").evaluate_script("this.offsetHeight")).to be < 60
      expect(address_params).to eq({})
    end
  end

  it "goes to a day from the strip and a week on with the arrows, and says the new day once", js: true do
    open_phone(date: "2027-03-16")
    status = head.find("[role=status]", visible: :all)
    expect(status.text(:all)).to eq("")

    day_button("2027-03-17").click

    expect(page).to have_css("#calendar .fc-timegrid-event", text: "Later shift")
    expect(shown_day).to eq("2027-03-17")
    expect(status.text(:all)).to eq("Wednesday, March 17")
    expect(address_params).to eq("date" => "2027-03-17")

    head.find("[aria-label='Next week']").click
    expect(page).to have_css("#calendar .fc-timegrid-col[data-date='2027-03-24']")
    expect(shown_day).to eq("2027-03-24")
    expect(address_params).to eq("date" => "2027-03-24")

    head.find("[aria-label='Previous week']").click
    expect(page).to have_css("#calendar .fc-timegrid-col[data-date='2027-03-17']")
  end

  it "takes the date out of the address on today", js: true do
    open_phone(date: "2027-03-16")
    head.find("[aria-label='Next week']").click
    expect(address_params).to eq("date" => "2027-03-23")

    log_in_as(admin, to: admin_calendar_index_path)
    wait_for_admin_calendar_scripts
    day = today.sunday? ? today + 1 : today - 1
    day_button(day.to_s).click
    expect(address_params).to eq("date" => day.to_s)
    day_button(today.to_s).click
    expect(address_params).to eq({})
  end

  it "lists the week with the people of each event and the most away while it runs", js: true do
    open_phone(date: "2027-03-16")
    bar = tuesday.all(".away-button").map(&:text)
    expect(bar).to eq(%w[1 2 1])

    view_button("List").click

    expect(page).to have_css("#calendar .fc-list-event", count: 4)
    expect(page).to have_css("#calendar .fc-list-day", count: 2)
    expect(view_button("List")["aria-pressed"]).to eq("true")
    expect(rows[0]).to eq("8:00am – 11:00am Build shift Yara Yellow 2 away")
    expect(rows[1]).to eq("10:00am – 11:00am Team meeting Yara Yellow, Dana Dark 2 away")
    # 1pm to 3pm: Dana alone, until 2pm
    expect(rows[2]).to eq("1:00pm – 3:00pm Laser training Dana Dark 1 away")
    expect(rows[3]).to eq("9:00am – 10:00am Later shift Yara Yellow")
    expect(page).to have_no_css("#calendar .away-button")
    expect(address_params).to eq("date" => "2027-03-16", "view" => "list")
    edge = find("#calendar .fc-list-event", text: "Build shift").find(".fc-list-event-dot")
    expect(edge.evaluate_script("getComputedStyle(this).borderLeftColor")).to eq("rgb(255, 215, 0)")
    expect(past_the_window).to eq([])

    day_button("2027-03-17").click
    expect(shown_day).to eq("2027-03-17")
    expect(address_params).to eq("date" => "2027-03-17", "view" => "list")

    view_button("Day").click
    expect(page).to have_css("#calendar .fc-timegrid-event", text: "Later shift")
    expect(address_params).to eq("date" => "2027-03-17")
  end

  it "counts only the staff ticked in the list too", js: true do
    open_phone(date: "2027-03-16", view: "list")
    expect(page).to have_css(".phone-row-away", text: "2 away", count: 2)

    open_filters
    uncheck "checkbox-#{dana.id}", allow_label_click: true

    expect(page).to have_css(".phone-row-away", text: "1 away", count: 2)
    expect(page).to have_no_css(".phone-row-away", text: "2 away")
  end

  { "day" => "#calendar .fc-timegrid-event", "list" => "#calendar .fc-list-event" }.each do |view, entry|
    it "shows that a changed day of a published series is a draft now, saved from the #{view}", js: true do
      create(:event, space: space, title: "Weekly huddle", event_type: "shift", draft: false,
                     start_time: at(15), end_time: at(16),
                     recurrence_rule: "DTSTART;TZID=America/Toronto:20270316T150000\nRRULE:FREQ=WEEKLY;BYDAY=TU")
      open_phone(date: "2027-03-16", view: view)
      open_from(entry, "Weekly huddle")
      find("#update_dropdown > button").click
      click_button "Update"

      expect(page).to have_css("#flash .alert", text: "is now a draft")
      expect(page).to have_no_css("#eventModal.show")
      wait_until("the message is not in sight") { in_sight?("#flash .alert") }
    end
  end

  it "shows a refusal in the dialog after Save at the dialog's end", js: true do
    open_phone(date: "2027-03-16", height: 640)
    open_from("#calendar .fc-timegrid-event", "Build shift")
    Event.find_by!(title: "Build shift").update_columns(start_time: at(9), end_time: at(12))

    within("#eventModal") { click_button "Update" }

    wait_until("the refusal is not in sight") { in_sight?("#calendar_dialog_alert .alert-danger") }
  end

  def open_from(entry, title)
    find(entry, text: title).click
    expect(page).to have_css("#eventModal[data-shown='true']")
  end

  it "keeps the view and the day over a reload and Back", js: true do
    open_phone(date: "2027-03-16")
    day_button("2027-03-17").click
    view_button("List").click
    expect(address_params).to eq("date" => "2027-03-17", "view" => "list")

    page.refresh
    expect(page).to have_css("#calendar .fc-list-event", count: 4)
    expect(shown_day).to eq("2027-03-17")

    visit staff_my_calendar_index_path
    expect(page).to have_css("h1", text: "My Work Schedule")
    page.go_back
    expect(page).to have_css("#admin_calendar #calendar .fc-list-event", count: 4)
    expect(shown_day).to eq("2027-03-17")
  end

  %w[week month].each do |view|
    it "shows the day for an address of the #{view}, which stays until something is chosen", js: true do
      open_phone(date: "2027-03-16", view: view)

      expect(page).to have_css("#calendar .fc-timeGridDay-view")
      expect(page).to have_css("#calendar .fc-timegrid-event", text: "Build shift")
      expect(address_params).to eq("date" => "2027-03-16", "view" => view)

      day_button("2027-03-17").click
      expect(address_params).to eq("date" => "2027-03-17")
    end
  end

  it "goes back to the week from 768px on and to the day under it, on the same day", js: true do
    open_phone(date: "2027-03-16", view: "month")
    day_button("2027-03-16").click
    day_button("2027-03-18").click

    as_a_phone(width: 768)
    expect(page).to have_css("#calendar .fc-timeGridWeek-view .fc-timegrid-col[data-date='2027-03-18']")
    expect(page).to have_css("#calendar .fc-toolbar-title")
    expect(page).to have_css("#addEventButton")
    expect(page).to have_no_css(".calendar-phone-head")
    expect(page).to have_no_css(".calendar-phone-filters")

    as_a_phone(width: 767)
    expect(page).to have_css("#calendar .fc-timeGridDay-view .fc-timegrid-col[data-date='2027-03-18']")
    expect(page).to have_no_css("#calendar .fc-toolbar")
    expect(shown_day).to eq("2027-03-18")
  end

  it "prints the week of a wider window, though the paper is narrower than 768px", js: true do
    page.current_window.resize_to(1280, 900)
    open_calendar(date: "2027-03-16")
    page.execute_script(<<~JS)
      window.addEventListener("afterprint", () => {
        const shown = (css) => getComputedStyle(document.querySelector(css)).display !== "none";
        window.printed = [document.querySelector("#calendar .fc-view").classList[0],
                          shown("#calendar_filters"), shown(".calendar-phone-filters")];
      });
    JS

    page.driver.browser.execute_cdp("Page.printToPDF", paperWidth: 8.5, paperHeight: 11)

    expect(page.evaluate_script("window.printed")).to eq(["fc-timeGridWeek-view", true, false])
    expect(page).to have_css("#calendar .fc-timeGridWeek-view")
  end

  it "keeps a month of a wider window for when it is wide again", js: true do
    page.current_window.resize_to(1280, 900)
    open_calendar(date: "2027-03-16", view: "month")
    expect(page).to have_css("#calendar .fc-dayGridMonth-view")

    as_a_phone(width: 767)
    expect(page).to have_css("#calendar .fc-timeGridDay-view")
    expect(address_params).to eq("date" => "2027-03-16", "view" => "month")

    as_a_phone(width: 768)
    expect(page).to have_css("#calendar .fc-dayGridMonth-view")
  end

  it "opens the form for an hour from a tap on a free time", js: true do
    open_phone(date: "2027-03-16")

    tap_at(*point_at("16:00"))

    expect(open_dialog_times).to eq(["2027-03-16T16:00", "2027-03-16T17:00"])
    expect(find("#eventModalLabel").text).to eq("Add Event")
    expect(page).to have_css("#eventModal.show", count: 1)
  end

  it "opens the form once for a time held and dragged", js: true do
    open_phone(date: "2027-03-16")
    x, y = point_at("16:00")

    touch("touchStart", x, y)
    # the long press of FullCalendar, which marks the chosen time
    expect(page).to have_no_css("#calendar .fc-event-mirror")
    page.driver.browser.action.pause(duration: 1.2).perform
    (1..4).each { |step| touch("touchMove", x, y + (step * 20)) }
    expect(page).to have_css("#calendar .fc-event-mirror")
    touch("touchEnd")

    # 80px down from 4pm, whose half-hour slots are about 22px high
    expect(open_dialog_times).to eq(["2027-03-16T16:00", "2027-03-16T18:00"])
  end

  it "chooses the half-hour held, when the drag ends on the slot it began on", js: true do
    open_phone(date: "2027-03-16")
    x, y = point_at("16:00")

    touch("touchStart", x, y)
    page.driver.browser.action.pause(duration: 1.2).perform
    touch("touchMove", x, y + 17)
    expect(page).to have_css("#calendar .fc-event-mirror")
    touch("touchEnd")
    after_the_touch

    expect(open_dialog_times).to eq(["2027-03-16T16:00", "2027-03-16T16:30"])
  end

  it "opens no form from a swipe across the day", js: true do
    open_phone(date: "2027-03-16")
    x, y = point_at("16:00")

    touch("touchStart", x + 90, y)
    touch("touchMove", x - 60, y)
    touch("touchEnd")
    after_the_touch

    expect(page).to have_no_css("#eventModal[data-shown]", visible: :all)
  end

  it "opens no form from the tap that closes a drafts menu", js: true do
    shift("Draft shift", 16, yara, draft: true)
    open_phone(date: "2027-03-16")
    open_filters
    find("#publish_drafts_button").click
    expect(page).to have_css("[data-question]", text: "Publish 1 draft?")

    tap_at(*point_at("19:00"))
    after_the_touch

    expect(page).to have_no_css(".dropdown-menu.show")
    expect(page).to have_no_css("#eventModal[data-shown]", visible: :all)
    # the same place opens the form once no menu is open
    tap_at(*point_at("19:00"))
    expect(page).to have_css("#eventModal.show")
  end

  it "counts again in an open drafts menu when the window turns it into the week", js: true do
    shift("Draft shift", 16, yara, draft: true)
    create(:event, space: space, title: "Other draft", event_type: "shift", draft: true,
                   start_time: at(9, 17), end_time: at(10, 17))
    open_phone(date: "2027-03-16")
    open_filters
    find("#delete_drafts_button").click
    expect(page).to have_css("[data-question]", text: "Delete 1 draft?")

    as_a_phone(width: 844, height: 390)

    expect(page).to have_css("#delete_drafts_button", text: "Delete This Week's Drafts")
    expect(page).to have_css("[data-question]", text: "Delete 2 drafts?")
  end

  it "counts the day chosen in the strip after its drafts menu was open", js: true do
    create(:event, space: space, title: "Other draft", event_type: "shift", draft: true,
                   start_time: at(9, 17), end_time: at(10, 17))
    open_phone(date: "2027-03-16")
    open_filters
    find("#delete_drafts_button").click
    expect(page).to have_css("[data-question]", text: /\S/)

    day_button("2027-03-17").click
    find("#delete_drafts_button").click

    expect(page).to have_css("[data-question]", text: "Delete 1 draft?")
  end

  it "keeps the head and the calendar inside a narrow window in French, whatever the month", js: true do
    [360, 320].each do |width|
      as_a_phone(width:, height: 640)
      log_in_as(admin, to: admin_calendar_index_path(date: "2026-12-16", locale: "fr"))
      wait_for_admin_calendar_scripts
      expect(head).to have_css(".calendar-phone-title", text: "Décembre 2026")
      expect(past_the_window).to eq([])
      expect(past_the_window_in_any_month(2027)).to eq([])
    end
  end

  it "has a button back to today in the present view, when today is not in the week shown", js: true do
    open_phone(date: "2027-03-16", view: "list", width: 320, height: 640)
    button = head.find("button", exact_text: "Today")
    expect(button.evaluate_script("this.offsetHeight")).to be >= 44
    expect(past_the_window).to eq([])

    button.click

    expect(shown_day).to eq(today.to_s)
    expect(head).to have_no_button("Today", exact: true)
    expect(address_params).to eq("view" => "list")
    expect(head).to have_css("[data-date='#{today}']:focus")
  end

  it "has arrows wide enough for a finger", js: true do
    open_phone(date: "2027-03-16")

    widths = head.all(".calendar-phone-arrow").map { |arrow| arrow.evaluate_script("this.offsetWidth") }

    expect(widths.min).to be >= 44
  end

  it "lets the page scroll on past the day's end, which a wider window does not", js: true do
    open_phone(date: "2027-03-16")
    scroller = "getComputedStyle(document.querySelector('#calendar .fc-scroller-liquid-absolute')).overscrollBehaviorY"
    expect(page.evaluate_script(scroller)).to eq("auto")

    as_a_phone(width: 1280)
    expect(page).to have_css("#calendar .fc-timeGridWeek-view")
    expect(page.evaluate_script(scroller)).to eq("contain")
  end

  it "shows no warning on the filters button of a browser that keeps the old calendar", js: true do
    script = page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument",
                                             source: "delete HTMLElement.prototype.showPopover")
    as_a_phone
    open_calendar(date: "2027-03-16")

    expect(page).to have_css("#calendar .fc-timeGridWeek-view")
    expect(page).to have_css(".calendar-phone-filters")
    expect(page).to have_no_css(".calendar-phone-filters-sign", visible: true)
  ensure
    if script
      page.driver.browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument",
                                      identifier: script["identifier"])
    end
  end

  it "keeps the list and the day when the device is turned and back, this week too", js: true do
    as_a_phone
    log_in_as(admin, to: admin_calendar_index_path(view: "list"))
    wait_for_admin_calendar_scripts
    day = today.sunday? ? today + 1 : today - 1
    day_button(day.to_s).click
    expect(address_params).to eq("date" => day.to_s, "view" => "list")

    as_a_phone(width: 844, height: 390)
    expect(page).to have_css("#calendar .fc-timeGridWeek-view")
    expect(address_params).to eq("date" => day.to_s, "view" => "list")

    as_a_phone
    expect(page).to have_css("#calendar .fc-listWeek-view")
    expect(shown_day).to eq(day.to_s)
  end

  it "keeps a Saturday when a week without weekends is narrowed and widened", js: true do
    page.current_window.resize_to(1280, 900)
    open_calendar(date: "2027-03-16")
    find("#calendar .fc-toggleWeekends-button").click
    expect(page).to have_no_css("#calendar .fc-timegrid-col[data-date='2027-03-20']")
    as_a_phone
    day_button("2027-03-20").click
    expect(shown_day).to eq("2027-03-20")

    as_a_phone(width: 844, height: 390)
    expect(page).to have_css("#calendar .fc-timegrid-col[data-date='2027-03-16']")
    expect(page).to have_no_css("#calendar .fc-timegrid-col[data-date='2027-03-20']")

    as_a_phone
    expect(page).to have_css("#calendar .fc-timegrid-col[data-date='2027-03-20']")
    expect(shown_day).to eq("2027-03-20")
  end

  it "counts, on each day of an event over midnight, those away on that day", js: true do
    late = create(:event, space: space, title: "Night shift", event_type: "shift", draft: false,
                          start_time: at(22, 15), end_time: at(2, 16))
    create(:event_assignment, event: late, user: yara)
    away(dana, at(20, 15), at(23, 15), title: "Evening")
    open_phone(date: "2027-03-15", view: "list")

    night = all("#calendar .fc-list-event", text: "Night shift")
    expect(night.map { |row| row.text.squish[/\d+ away/] }).to eq(["1 away", nil])
  end

  it "asks each feed once for a week, and gives the week's hours in both views", js: true do
    open_phone(date: "2027-03-16")
    asked = <<~JS
      performance.getEntriesByType("resource").filter((entry) => entry.name.includes("start=")).length
    JS
    expect(page).to have_css("#calendar .fc-timegrid-event", text: "Build shift")
    first = page.evaluate_script(asked)
    expect(first).to be >= 2
    open_filters
    hours = find("[data-user-id='#{yara.id}']").text

    day_button("2027-03-17").click
    expect(page).to have_css("#calendar .fc-timegrid-event", text: "Later shift")
    expect(find("[data-user-id='#{yara.id}']").text).to eq(hours)
    view_button("List").click
    expect(page).to have_css("#calendar .fc-list-event", count: 4)
    expect(find("[data-user-id='#{yara.id}']").text).to eq(hours)

    expect(hours).to eq("5 hrs")
    expect(page.evaluate_script(asked)).to eq(first)
  end

  it "never lists a row of the away bar", js: true do
    away(dana, at(0), at(0, 17), title: "All day")
    open_phone(date: "2027-03-16")
    expect(page).to have_css("#calendar .away-piece")

    list, untitled = page.evaluate_script(<<~JS)
      (() => {
        document.querySelector(".calendar-phone-views [data-calendar-phone-head-view-param='listWeek']").click();
        return [
          Boolean(document.querySelector("#calendar .fc-listWeek-view")),
          [...document.querySelectorAll("#calendar .fc-list-event")]
            .filter((row) => row.getClientRects().length && !row.querySelector(".phone-row-title")?.textContent).length,
        ];
      })()
    JS

    expect(list).to be(true)
    expect(untitled).to eq(0)
  end

  it "opens the form from the head's button for the day shown, at nine", js: true do
    open_phone(date: "2027-03-18")

    head.find("button", text: "+ Add").click

    expect(open_dialog_times).to eq(["2027-03-18T09:00", "2027-03-18T10:00"])
  end

  it "gives the focus back to the head's button after a form opened by a tap", js: true do
    open_phone(date: "2027-03-16")
    tap_at(*point_at("16:00"))
    expect(page).to have_css("#eventModal.show")
    wait_for_page_settled

    accept_confirm { find("#eventModal .modal-header .btn-close").click }

    expect(page).to have_css(".calendar-phone-action:focus")
  end

  it "opens the away list from the bar, and no form from it or from the tap that closes it", js: true do
    open_phone(date: "2027-03-16")
    bar = tuesday.find(".away-button[aria-label^='2 people away']")
    bar.evaluate_script("this.scrollIntoView({ block: 'center', behavior: 'instant' })")
    top, bottom, left, right = box(bar)

    tap_at((left + right) / 2, (top + bottom) / 2)
    expect(page).to have_css(".away-list:popover-open")
    after_the_touch
    expect(page).to have_no_css("#eventModal[data-shown]", visible: :all)

    tap_at(*point_at("19:00"))
    after_the_touch
    expect(page).to have_no_css(".away-list:popover-open")
    expect(page).to have_no_css("#eventModal[data-shown]", visible: :all)

    tap_at(*point_at("19:00"))
    expect(open_dialog_times).to eq(["2027-03-16T19:00", "2027-03-16T20:00"])
  end

  it "opens the form from the head's button, in a dialog as wide as the window with its buttons in reach", js: true do
    open_phone(date: "2027-03-16", width: 360, height: 640)
    add = head.find("button", text: "+ Add")
    expect(add["aria-label"]).to eq("+ Add Event")

    add.click

    expect(page).to have_css("#eventModal.show #save_button")
    expect(find("#eventModal .modal-content").evaluate_script("this.offsetWidth")).to eq(360)
    expect(find("#eventModal .modal-content").evaluate_script("this.scrollWidth > this.clientWidth")).to be(false)
    wait_for_page_settled
    accept_confirm { find("#eventModal .modal-header .btn-close").click }
    expect(page).to have_no_css("#eventModal.show")
    expect(page).to have_css(".calendar-phone-action:focus", text: "+ Add")
  end

  it "opens an event from its row of the list and counts the drafts of what is shown", js: true do
    shift("Draft shift", 16, yara, draft: true)
    open_phone(date: "2027-03-16", view: "list")

    find("#calendar .phone-row-words", text: "Team meeting").click
    expect(page).to have_css("#eventModalLabel", text: "Edit Event")
    wait_for_page_settled
    accept_confirm { find("#eventModal .modal-header .btn-close").click }
    expect(page).to have_no_css("#eventModal.show")

    open_filters
    find("#publish_drafts_button", text: "Publish This Week's Drafts").click
    expect(page).to have_css("[data-question]", text: "Publish 1 draft?")

    view_button("Day").click
    expect(page).to have_css("#publish_drafts_button", text: "Publish This Day's Drafts")
    expect(page).to have_css("#delete_drafts_button", text: "Delete This Day's Drafts")
  end

  it "keeps the filters behind one button, closed as the page opens", js: true do
    open_phone(date: "2027-03-16")
    button = find(".calendar-phone-filters")
    count = all("#checkbox_container input[data-admin-calendar-target$='Calendar'], " \
                "#checkbox_container input[data-admin-calendar-target='staffEvents'], " \
                "#checkbox_container input[data-admin-calendar-target='eventType']", visible: :all).size
    expect(button.text.squish).to eq("People and filters (#{count})")
    expect(button["aria-expanded"]).to eq("false")
    expect(page).to have_no_css("#checkbox-#{dana.id}", visible: true)

    button.click

    expect(page).to have_css("#calendar_filters.show #staff_checkbox_container")
    expect(page).to have_css("#publish_drafts_button")
    expect(button["aria-expanded"]).to eq("true")
    uncheck "checkbox-events-#{dana.id}", allow_label_click: true
    uncheck "checkbox-events-#{yara.id}", allow_label_click: true
    expect(page).to have_no_css("#calendar .fc-timegrid-event", text: "Laser training")
  end

  it "shows the warning of a filter's unreadable calendar on the button", js: true do
    open_phone(date: "2027-03-16")
    expect(page).to have_no_css(".calendar-phone-filters-sign")

    page.execute_script("document.querySelector('[data-admin-calendar-target=unreadableStaff]').hidden = false")

    sign = ".calendar-phone-filters-sign"
    expect(find(".calendar-phone-filters")).to have_css(sign, text: "A linked calendar cannot be read.")
  end

  it "speaks French", js: true do
    admin.update!(locale: "fr") if admin.respond_to?(:locale)
    as_a_phone
    log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-16", locale: "fr"))
    wait_for_admin_calendar_scripts

    expect(head).to have_css(".calendar-phone-title", text: "Mars 2027")
    expect(view_button("Jour")["aria-pressed"]).to eq("true")
    expect(head.find(".calendar-phone-week [data-date='2027-03-16']").text(:all).squish).to include("mardi 16 mars")
    expect(head.find(".calendar-phone-action")["aria-label"]).to eq("+ Ajouter un événement")
    expect(head.find(".calendar-phone-action").text).to eq("+ Ajouter")
    expect(find(".calendar-phone-filters").text).to start_with("Personnes et filtres")
    expect(past_the_window).to eq([])
    view_button("Liste").click
    expect(page).to have_css(".phone-row-away", text: "2", count: 2)
  end

  %w[light dark].each do |theme|
    it "passes the accessibility audit, contrast included, in the #{theme} theme", js: true do
      open_phone(date: "2027-03-16")
      reload_in_theme(theme)
      expect(page).to have_css("#calendar .fc-timegrid-event", text: "Build shift")
      audit_accessibility("day #{theme}")
      audit_accessibility("day head #{theme}", only: %w[color-contrast])

      view_button("List").click
      expect(page).to have_css(".phone-row-away", text: "2 away")
      audit_accessibility("list #{theme}")
      audit_accessibility("list colours #{theme}", only: %w[color-contrast])
    end
  end

  it "moves to the new day when a page left open is looked at again, and at midnight", js: true do
    as_a_phone
    log_in_as(admin, to: admin_calendar_index_path)
    wait_for_admin_calendar_scripts
    expect(shown_day).to eq("2027-01-06")

    look_again_at(Time.find_zone!("America/Toronto").local(2027, 1, 10, 8))
    expect(head).to have_css("[data-date='2027-01-10'][data-today][aria-current='date']")

    # a second before midnight, and nothing but the page's own wait after it
    look_again_at(Time.find_zone!("America/Toronto").local(2027, 1, 10, 23, 59, 59))
    expect(head).to have_css("[data-date='2027-01-11'][data-today][aria-current='date']")
    expect(page).to have_css("#calendar .fc-timegrid-col[data-date='2027-01-11']")
  end

  it "closes an open drafts menu when the page moves to the new day by itself", js: true do
    draft = draft_on(16)
    as_a_phone
    browser_today(Date.new(2027, 3, 16))
    log_in_as(admin, to: admin_calendar_index_path)
    wait_for_admin_calendar_scripts
    open_filters
    find("#delete_drafts_button").click
    expect(page).to have_css("[data-question]", text: "Delete 1 draft?")

    look_again_at(Time.find_zone!("America/Toronto").local(2027, 3, 17, 8))

    expect(head).to have_css("[data-date='2027-03-17'][aria-current='date']")
    expect(page).to have_no_css(".dropdown-menu.show")
    expect(Event.exists?(draft.id)).to be(true)
  end

  it "keeps the day an address names when the day turns, and moves the mark", js: true do
    open_phone(date: "2027-01-04")

    look_again_at(Time.find_zone!("America/Toronto").local(2027, 1, 7, 8))

    expect(head).to have_css("[data-date='2027-01-07'][data-today]")
    expect(shown_day).to eq("2027-01-04")
  end

  it "brings the day chosen to the top of the list, or the next day with something", js: true do
    [4, 6, 8].each do |day|
      6.times do |i|
        create(:event, space: space, title: "Shift #{day}-#{i}", event_type: "shift", draft: false,
                       start_time: Time.find_zone!("America/Toronto").local(2027, 1, day, 9 + i),
                       end_time: Time.find_zone!("America/Toronto").local(2027, 1, day, 10 + i))
      end
    end
    open_phone(date: "2027-03-16", view: "list", width: 360, height: 640)

    head.find("button", exact_text: "Today").click
    at_the_top("2027-01-06")

    view_button("Day").click
    page.execute_script("window.scrollTo({ top: 0, behavior: 'instant' })")
    view_button("List").click
    at_the_top("2027-01-06")

    page.execute_script("window.scrollTo({ top: 0, behavior: 'instant' })")
    day_button("2027-01-07").click
    at_the_top("2027-01-08")
  end

  it "shows the address's day when a wider window is narrowed after stepping about", js: true do
    page.current_window.resize_to(1280, 900)
    log_in_as(admin, to: admin_calendar_index_path)
    wait_for_admin_calendar_scripts
    find("#calendar .fc-next-button").click
    find("#calendar .fc-prev-button").click
    expect(page).to have_css("#calendar .fc-timegrid-col[data-date='2027-01-06']")

    as_a_phone

    expect(shown_day).to eq("2027-01-06")
  end

  it "keeps the head's button on today after 11 at night", js: true do
    browser_today(today, hour: 23, minute: 10)
    as_a_phone
    log_in_as(admin, to: admin_calendar_index_path)
    wait_for_admin_calendar_scripts

    head.find("button", text: "+ Add").click

    expect(open_dialog_times).to eq(["2027-01-06T23:00", "2027-01-07T00:00"])
  end

  it "deletes the drafts of the day shown, and of the week once turned", js: true do
    tuesday_draft, wednesday_draft, monday_draft = [16, 17, 15].map { |day| draft_on(day) }
    open_phone(date: "2027-03-16")
    open_filters
    find("#delete_drafts_button").click
    expect(page).to have_css("[data-question]", text: "Delete 1 draft?")

    confirm_the_deletion

    wait_until("the day's draft was not deleted") { !Event.exists?(tuesday_draft.id) }
    expect(Event.where(id: [wednesday_draft.id, monday_draft.id]).count).to eq(2)

    # said by the page the deletion goes back to
    expect(page).to have_text("1 draft event(s) deleted")
    as_a_phone(width: 844, height: 390)
    expect(page).to have_css("#delete_drafts_button", text: "Delete This Week's Drafts")
    find("#delete_drafts_button").click
    expect(page).to have_css("[data-question]", text: "Delete 2 drafts?")
    confirm_the_deletion

    wait_until("the week's drafts were not deleted") { Event.where(draft: true).none? }
  end

  it "does not scroll away from the time tapped when its form closes", js: true do
    open_phone(date: "2027-03-16", width: 360, height: 640)
    tap_at(*point_at("16:00"))
    expect(page).to have_css("#eventModal.show")
    wait_for_page_settled
    before = page.evaluate_script("window.scrollY")

    accept_confirm { find("#eventModal .modal-header .btn-close").click }

    expect(page).to have_css(".calendar-phone-action:focus")
    expect(page.evaluate_script("window.scrollY")).to be_within(2).of(before)
  end

  it "leaves the words of the list room beside the count, with large text", js: true do
    open_phone(date: "2027-03-16", view: "list")
    expect(page).to have_css(".phone-row-away", text: "2 away", count: 2)

    page.execute_script("document.documentElement.style.fontSize = '32px'")

    widths = all(".phone-row-words").map { |words| words.evaluate_script("this.offsetWidth") }
    expect(widths.min).to be >= 150
    expect(past_the_window).to eq([])
  end

  it "keeps both arrows beside the month, with large text", js: true do
    open_phone(date: "2027-03-16")

    page.execute_script("document.documentElement.style.fontSize = '32px'")

    tops = all(".calendar-phone-arrow").map { |arrow| arrow.evaluate_script("this.getBoundingClientRect().top") }
    expect(tops.uniq.size).to eq(1)
    expect(past_the_window).to eq([])
  end

  [320, 360].each do |width|
    %w[en fr].each do |locale|
      it "keeps the head inside #{width}px with large text, whatever the month, in #{locale}", js: true do
        as_a_phone(width:, height: 640)
        open_calendar(locale:)
        expect(page).to have_css(".calendar-phone-head")

        page.execute_script("document.documentElement.style.fontSize = '32px'")

        expect(past_the_window_in_any_month(2027)).to eq([])
      end
    end
  end

  it "fills the whole height of a phone on its side with the dialog", js: true do
    open_phone(date: "2027-03-16", width: 667, height: 375)

    head.find("button", text: "+ Add").click

    expect(page).to have_css("#eventModal.show #save_button")
    wait_for_page_settled
    expect(find("#eventModal .modal-content").evaluate_script("this.getBoundingClientRect().bottom")).to eq(375)
  end

  it "names the calendar after the month shown, for a screen reader", js: true do
    open_phone(date: "2027-03-16")

    calendar = find("#calendar[role=region]")
    expect(find(".calendar-phone-title")["id"]).to eq(calendar["aria-labelledby"])

    as_a_phone(width: 1280)
    expect(page).to have_css("#calendar .fc-timeGridWeek-view")
    expect(page).to have_no_css("#calendar[role]")
  end

  it "puts Today beside the button on the second row, in French on the narrowest window", js: true do
    as_a_phone(width: 320, height: 640)
    log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-16", locale: "fr"))
    wait_for_admin_calendar_scripts

    tops = [".calendar-phone-today", ".calendar-phone-action", ".calendar-phone-title"].map do |css|
      head.find(css).evaluate_script("this.getBoundingClientRect().top + this.offsetHeight / 2")
    end
    expect(tops[0]).to be_within(2).of(tops[1])
    expect(tops[0]).to be > tops[2] + 30
    expect(past_the_window).to eq([])
  end

  it "leaves the old look as it is", js: true do
    NewLook.new(:calendar).choose(admin, false)
    as_a_phone
    open_calendar(date: "2027-03-16")

    expect(page).to have_css("#calendar .fc-timeGridWeek-view")
    expect(page).to have_css("#calendar .fc-toolbar-title")
    expect(page).to have_css("#addEventButton")
    expect(page).to have_css("#checkbox-#{dana.id}", visible: true)
    expect(page).to have_no_css(".calendar-phone-head, .calendar-phone-filters, .calendar-phone", visible: :all)
  end
end
