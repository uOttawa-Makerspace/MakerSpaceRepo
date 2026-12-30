# frozen_string_literal: true

require "rails_helper"

# In the new look, the admin calendar has a view with one row for each person, the days from left to right
# (staff_view.ts). The week of Sunday, March 14, 2027.
RSpec.describe "The staff view of the admin calendar", type: :system, skip_bullet: true do
  include_context "with the new look of the admin calendar"

  let!(:yara) { staff_with("Yara Yellow", "#ffd700") }
  let!(:dana) { staff_with("Dana Dark", "#1b1464") }

  def staff_button = find("#calendar .fc-staffWeek-button")

  def table = find("#calendar .staff-view")

  # Waits until no feed is on its way: before that, days and rows can still move, and nothing is said to be free.
  def loaded
    expect(page).to have_css("[data-admin-calendar-target='loading']", visible: :hidden)
  end

  def staff_table_drawn
    expect(page).to have_css("#calendar .staff-view tbody th")
    loaded
  end

  def open_staff_view(**params)
    open_calendar(view: "staff", **params)
    staff_table_drawn
  end

  def names = all("#calendar .staff-view tbody .staff-name").map(&:text)

  def person_row(name) = find("#calendar .staff-view tbody tr", text: name)

  # The cell of a person on a day of March.
  def day_cell(name, day = 16)
    # waited for: a list of the heads alone would be read before they are drawn
    find("#calendar .staff-view thead .staff-day[data-date='2027-03-#{day}']")
    column = all("#calendar .staff-view thead .staff-day").map { |head| head["data-date"] }.index("2027-03-#{day}")
    person_row(name).all("td")[column]
  end

  def block(name, label, day = 16) = day_cell(name, day).find(".staff-block[aria-label*='#{label}']")

  def heads = all("#calendar .staff-view thead .staff-day > span:first-child").map(&:text)

  # Counts each request as it starts: one still on its way is a request too.
  def count_requests
    page.execute_script(<<~JS)
      window.asked = 0
      const fetched = window.fetch
      window.fetch = (...request) => { window.asked += 1; return fetched(...request) }
    JS
  end

  def requests = page.evaluate_script("window.asked")

  def legend(kind) = find("#calendar .staff-key[data-key-of='#{kind}']").text

  def focused(script) = page.evaluate_script("document.activeElement.#{script}")

  before do
    away(yara, 9, 12, description: nil)
    away(dana, at(0, 17), at(0, 18), title: "Holiday", description: nil)
    shift("Open hours", 11, yara, hours: 2)
    shift("Laser class", 13, yara, dana)
    shift("Build shift", 15, dana, draft: true)
    Event.update_all(description: nil)
  end

  def shift_elsewhere(person, from, to, draft: false)
    event = create(:event, space: create(:space, name: "Brunsfield"), title: "Desk there", event_type: "shift",
                           draft: draft, start_time: at(from), end_time: at(to))
    create(:event_assignment, event: event, user: person)
  end

  it "is a third button beside the week and the month, asking only for the shifts in other spaces", js: true do
    open_calendar
    expect(page).to have_css("#calendar .away-button")
    count_requests

    staff_button.click

    expect(page).to have_css("#calendar .staff-view tbody th", count: 3)
    loaded
    expect(staff_button.text).to eq("Staff")
    expect(page).to have_current_path(/view=staff(&|$)/)
    expect(names).to eq(["Ada Admin", "Dana Dark", "Yara Yellow"])
    expect(heads).to eq(["Mon 3/15", "Tue 3/16", "Wed 3/17", "Thu 3/18", "Fri 3/19"])
    expect(requests).to eq(1)

    find("#calendar .fc-timeGridWeek-button").click
    expect(page).to have_css("#calendar .away-button")
    expect(page).to have_no_css("#calendar .staff-view")
    expect(page).to have_no_current_path(/view=/)
  end

  it "keeps the view through the arrows, today and a reload", js: true do
    open_staff_view

    find("#calendar .fc-next-button").click
    expect(page).to have_css("#calendar .staff-day", text: "3/23")
    loaded
    expect(person_row("Yara Yellow")).to have_text("free all week")
    find("#calendar .fc-today-button").click
    expect(page).to have_no_css("#calendar .staff-day", text: "3/23")

    page.refresh
    staff_table_drawn
  end

  it "shows each event and absence in the row of each person on it, in the week view's words", js: true do
    open_calendar
    week_words = drawn_event("Laser class").hover && find(".tooltip-inner").text
    staff_button.click
    staff_table_drawn

    expect(day_cell("Yara Yellow").all(".staff-block").map { |b| b["aria-label"] }).to eq([
      "Away · 9:00am – 12:00pm · Lecture · Yara Yellow",
      "Open hours · 11:00 – 1:00 · Yara Yellow · away then",
      week_words
    ])
    expect(day_cell("Dana Dark").all(".staff-block").map { |b| b["aria-label"] }).to eq([
      week_words,
      "✎ Build shift · 3:00 – 4:00 · Dana Dark · draft"
    ])
    expect(block("Yara Yellow", "Open hours")).to have_css(".staff-clash")
    expect(block("Yara Yellow", "Away").text).to eq("")
    expect(block("Dana Dark", "Away", 17)["aria-label"]).to eq("Away · All day · Holiday · Dana Dark")
    expect(person_row("Ada Admin")).to have_text("free all week")
    expect(day_cell("Ada Admin")).to have_no_css("*", text: /\S/)
  end

  it "has the sidebar's hours in each row", js: true do
    open_staff_view

    [yara, dana].each do |person|
      badge = find("#staff_checkbox_container .user-hours[data-user-id='#{person.id}']").text
      expect(person_row(person.name).find(".staff-total").text).to eq(badge)
    end
    expect(person_row("Yara Yellow").find(".staff-total").text).to eq("3 hrs")
  end

  it "places a block by the clock and lets events at once share the row, which does not grow", js: true do
    shift("Second desk", 13, yara)
    open_staff_view

    height = ->(element) { element.evaluate_script("this.getBoundingClientRect().height") }
    track = day_cell("Yara Yellow").find(".staff-track")
    expect(height.call(track)).to eq(height.call(day_cell("Ada Admin").find(".staff-track")))
    one = block("Yara Yellow", "Laser class")
    other = block("Yara Yellow", "Second desk")
    expect(height.call(one)).to be_within(0.5).of(height.call(track) / 2)
    expect(box(one)[0]).not_to eq(box(other)[0])
    _, _, left, right = box(day_cell("Yara Yellow"))
    expect((box(one)[2] - left) / (right - left)).to be_within(0.03).of(0.5)
  end

  it "has the rows and blocks the sidebar's filters leave", js: true do
    open_staff_view

    uncheck "checkbox-events-#{yara.id}", allow_label_click: true
    expect(block("Yara Yellow", "Away")).to be_visible
    expect(day_cell("Yara Yellow")).to have_no_css(".staff-block[aria-label^='Open hours']")

    uncheck "checkbox-#{yara.id}", allow_label_click: true
    expect(page).to have_no_css("#calendar .staff-view tbody tr", text: "Yara Yellow")
    expect(names).to eq(["Ada Admin", "Dana Dark"])
  end

  it "shows a shift in another space as a plain block with its name, only in this view", js: true do
    shift_elsewhere(yara, 14, 16)
    open_staff_view

    there = block("Yara Yellow", "Brunsfield")
    expect(there["aria-label"]).to eq("Brunsfield · 2:00 – 4:00 · Yara Yellow")
    expect(there.text).to eq("Brunsfield")
    expect(person_row("Yara Yellow").find(".staff-total").text).to eq("3 hrs")
    expect(legend("elsewhere")).to eq("In another space")
    there.click
    expect(page).to have_no_css("#eventModal[data-shown]", visible: :all)

    find("#calendar .fc-timeGridWeek-button").click
    expect(page).to have_css("#calendar .away-button")
    expect(page).to have_no_css("#calendar .fc-event", text: "Brunsfield")
  end

  # While a feed loads FullCalendar draws the rows it had, those of the view left too.
  it "draws no shift elsewhere in the month while its events are on their way", js: true do
    shift_elsewhere(yara, 14, 16)
    open_staff_view
    expect(block("Yara Yellow", "Brunsfield")).to be_visible
    page.execute_script(<<~JS)
      const fetched = window.fetch
      window.fetch = (url, ...rest) => String(url).includes("/events/json/")
        ? new Promise(() => {}) : fetched(url, ...rest)
    JS

    find("#calendar .fc-dayGridMonth-button").click

    tuesday = find("#calendar .fc-daygrid-day[data-date='2027-03-16']")
    expect(tuesday).to have_css(".fc-event", count: 4)
    expect(page).to have_css("[data-admin-calendar-target='loading']")
  end

  it "keeps the sign and the number of others of a shared row beside the title", js: true do
    shift("Long desk", 9, dana, yara, hours: 4)
    shift_elsewhere(dana, 9, 13)
    page.current_window.resize_to(1900, 1100)
    open_staff_view

    here = block("Dana Dark", "Long desk")
    sign = box(here.find(".staff-clash"))
    title = here.find(".staff-title").evaluate_script(<<~JS)
      (() => {
        const range = document.createRange();
        range.selectNodeContents(this);
        return range.getBoundingClientRect().left;
      })()
    JS
    expect(title).to be >= sign[3] - 0.5
    ends = here.find(".staff-title").evaluate_script(
      "this.getBoundingClientRect().right - parseFloat(getComputedStyle(this).paddingRight)"
    )
    expect(ends).to be <= box(here.find(".staff-more"))[2] + 0.5
  end

  it "writes hour labels that do not run into each other", js: true do
    shift("Early setup", 7, dana)
    shift("Evening class", 18, yara)
    # something on Saturday: seven days are narrower than five
    away(yara, at(9, 20), at(12, 20))
    page.current_window.resize_to(1280, 1000)
    open_staff_view
    expect(page).to have_css("#calendar .staff-day", count: 7)
    expect(page).to have_css("#calendar .staff-view[data-few-hours]")

    gaps = page.evaluate_script(<<~JS)
      [...document.querySelectorAll("#calendar .staff-hours")].flatMap((day) => {
        const drawn = [...day.children].map((hour) => hour.getBoundingClientRect()).filter((box) => box.width);
        return drawn.slice(1).map((box, i) => box.left - drawn[i].right);
      })
    JS
    expect(gaps).not_to be_empty
    expect(gaps.min).to be >= 6
  end

  def emulate_media(media) = page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: media)

  # The width of each hour label of the first day, none where it is not drawn.
  def hour_labels
    page.evaluate_script(<<~JS)
      [...document.querySelector("#calendar .staff-hours").children].map((hour) => hour.getBoundingClientRect().width)
    JS
  end

  # The paper takes every second label, though the screen had room for all of them.
  it "prints every second hour label of a week that shows them all", js: true do
    away(yara, at(9, 20), at(12, 20))
    page.current_window.resize_to(1900, 1000)
    open_staff_view
    expect(page).to have_css("#calendar .staff-day", count: 7)
    expect(page).to have_no_css("#calendar .staff-view[data-few-hours]")
    expect(hour_labels).to all(be_positive)

    emulate_media("print")

    drawn = hour_labels.map(&:positive?)
    expect(drawn).to eq(drawn.each_index.map(&:even?))
  ensure
    emulate_media("")
  end

  # The paper is narrower than a screen: nothing may be left in a box that scrolls.
  it "prints all seven days", js: true do
    away(yara, at(9, 20), at(12, 20))
    page.current_window.resize_to(800, 1000)
    open_staff_view
    expect(page).to have_css("#calendar .staff-day", count: 7)

    emulate_media("print")

    cut = table.evaluate_script("this.scrollWidth - this.clientWidth")
    expect(cut).to be <= 0
  ensure
    emulate_media("")
  end

  # The keyboard scrolls what it reaches into the window; the sticky header and names lie over the table there.
  it "brings a block the keyboard reaches out from under the header", js: true do
    30.times { |i| staff_with("Person #{i} Manyfold", "#777777") }
    open_staff_view
    reached = block("Yara Yellow", "Open hours")
    reached.execute_script(<<~JS)
      window.scrollBy({ top: this.getBoundingClientRect().top - 5, behavior: "instant" })
    JS

    reached.execute_script("this.previousElementSibling.focus({ preventScroll: true })")
    press_key(:tab)

    expect(focused("getAttribute('aria-label')")).to start_with("Open hours")
    head = box(find("#calendar .staff-view thead .staff-corner"))
    # the page scrolls smoothly
    wait_until("the block is behind the header") { box(reached)[0] >= head[1] - 1 }
  end

  it "keeps the edges of its events and samples in a contrast theme", js: true do
    shift_elsewhere(yara, 14, 16)
    open_staff_view
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia",
                                    features: [{ name: "forced-colors", value: "active" }])

    edge = ->(element) { element.evaluate_script("parseFloat(getComputedStyle(this).borderTopWidth)") }
    expect(edge.call(block("Yara Yellow", "Laser class"))).to be >= 1
    %w[away assigned elsewhere].each do |kind|
      expect(edge.call(find("#calendar .staff-key[data-key-of='#{kind}'] .staff-sample"))).to be >= 1
    end
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [])
  end

  it "warns on an event here while the person is on a shift elsewhere, and drops it with their events", js: true do
    shift_elsewhere(dana, 13, 15, draft: true)
    open_staff_view

    expect(block("Dana Dark", "Laser class")["aria-label"]).to end_with("in another space then")
    expect(block("Dana Dark", "Brunsfield")["data-draft"]).to eq("")
    expect(page).to have_css("#calendar .staff-key", text: "Away or in another space then")

    uncheck "checkbox-events-#{dana.id}", allow_label_click: true

    expect(person_row("Dana Dark")).to have_text("events hidden")
    expect(day_cell("Dana Dark")).to have_no_css(".staff-block[aria-label*='Brunsfield']")
  end

  it "leaves an empty weekend out and says so, and brings both days back with something on one", js: true do
    open_staff_view
    expect(page).to have_css("#calendar .staff-day", count: 5)
    expect(legend("weekend")).to eq("Saturday and Sunday are empty and not shown.")

    away(yara, at(9, 20), at(12, 20))
    page.refresh
    staff_table_drawn

    expect(page).to have_css("#calendar .staff-day", count: 7)
    expect(page).to have_no_css("#calendar .staff-key[data-key-of='weekend']")
    # hidden by a filter, it is still not empty
    uncheck "checkbox-#{yara.id}", allow_label_click: true
    expect(person_row("Yara Yellow")).to have_text("absences hidden")
    expect(page).to have_css("#calendar .staff-day", count: 7)
  end

  it "says free only of somebody nothing is hidden of", js: true do
    open_staff_view
    expect(person_row("Ada Admin")).to have_text("free all week")
    expect(legend("free")).to eq("Empty means free")

    uncheck "checkbox-#{admin.id}", allow_label_click: true
    expect(person_row("Ada Admin")).to have_text("absences hidden")
    expect(person_row("Ada Admin")).to have_no_text("free all week")

    uncheck "checkbox-shift", allow_label_click: true
    expect(person_row("Yara Yellow")).to have_text("events hidden")
    expect(page).to have_no_text("free all week")
    expect(legend("free")).to eq("Empty: nothing shown")
  end

  it "stays where it was scrolled sideways when a filter draws it anew", js: true do
    page.current_window.resize_to(800, 900)
    open_staff_view
    expect(page).to have_css("#calendar .staff-view[data-scrolls]")
    table.execute_script("this.scrollLeft = 80")

    uncheck "checkbox-#{yara.id}", allow_label_click: true

    expect(person_row("Yara Yellow")).to have_text("absences hidden")
    expect(table.evaluate_script("this.scrollLeft")).to eq(80)
  end

  # An option that is set mounts the view anew, without a new answer of a feed to draw it again. Its own button does
  # nothing in this view and is not shown; the option stays the calendar's, so it is pressed by script.
  it "keeps its tooltips and its measuring when an option is set", js: true do
    open_staff_view
    expect(page).to have_no_css("#calendar .fc-toggleEventOverlap-button")

    page.execute_script("document.querySelector('#calendar .fc-toggleEventOverlap-button').click()")
    block("Yara Yellow", "Away").execute_script("this.focus()")
    expect(page).to have_css(".tooltip-inner", text: "Away · 9:00am")
    page.current_window.resize_to(800, 900)
    expect(page).to have_css("#calendar .staff-view[data-scrolls]")
  end

  it "fits a French week drawn from 7:00 to 22:00 without a scrollbar of its own", js: true do
    shift("Early setup", 7, dana)
    shift("Evening class", 20, yara, hours: 2)
    log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-16", view: "staff", locale: "fr"))
    wait_for_admin_calendar_scripts
    expect(page).to have_css("#calendar .staff-view tbody th", count: 3)
    loaded

    expect(page).to have_css("#calendar .staff-hours span", text: "19")
    expect(page).to have_no_css("#calendar .staff-hours span", text: "21")
    expect(page).to have_no_css("#calendar .staff-view[data-scrolls]")
  end

  it "marks what lies outside the hours at the edge of the day, and opens it", js: true do
    shift("Night shift", 22, dana)
    open_staff_view

    mark = day_cell("Dana Dark").find(".staff-out[aria-label^='Night shift']")
    expect(mark["data-edge"]).to eq("after")
    expect(box(mark)[3]).to be_within(2).of(box(day_cell("Dana Dark"))[3])
    mark.click

    expect(page).to have_css("#eventModalLabel", text: "Edit Event")
  end

  it "keeps the marks at the edges beside the blocks, the hours true in every row", js: true do
    shifts_at_both_edges(yara, dana)
    page.current_window.resize_to(1280, 900)
    open_staff_view

    [["Yara Yellow", "Dawn shift", "before"], ["Dana Dark", "Late shift", "after"]].each do |name, title, edge|
      cell = day_cell(name)
      drawn = block(name, title)
      mark = box(cell.find(".staff-out[data-edge='#{edge}']"))
      expect(edge == "before" ? box(drawn)[2] - mark[3] : mark[2] - box(drawn)[3]).to be >= -0.5
      expect(reached?(drawn)).to be(true)
    end
    bar = ->(name, day) { box(day_cell(name, day).find(".staff-track")).values_at(2, 3) }
    expect(bar.call("Ada Admin", 16)).to eq(bar.call("Dana Dark", 16))
    # a day without a mark keeps its whole width
    expect(bar.call("Ada Admin", 17).then { |l, r| r - l }).to be > bar.call("Ada Admin", 16).then { |l, r| r - l }
    head = find("#calendar .staff-day[data-date='2027-03-16']")
    expect(labels_off_their_lines(head, day_cell("Ada Admin").find(".staff-track"))).to eq([])

    block("Dana Dark", "Late shift").click
    expect(page).to have_css("#eventModalLabel", text: "Edit Event")
  end

  it "prints an absence as it is drawn", js: true do
    open_staff_view

    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "print")

    drawn = block("Yara Yellow", "Away")
    expect(drawn.evaluate_script("getComputedStyle(this).printColorAdjust")).to eq("exact")
    swatch = person_row("Yara Yellow").find(".staff-swatch")
    expect(swatch.evaluate_script("getComputedStyle(this).printColorAdjust")).to eq("exact")
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "")
  end

  it "counts a draft it draws as one on screen", js: true do
    open_staff_view
    expect(block("Dana Dark", "Build shift")["data-muted"]).to eq("draft")

    click_button "Publish This Week's Drafts"

    expect(page).to have_css("#checkbox_container [data-question]", exact_text: "Publish 1 draft?")
  end

  it "opens the dialogs by a press and by the keyboard, and says each block in a tooltip", js: true do
    open_staff_view

    block("Dana Dark", "Build shift").click
    expect(page).to have_css("#eventModalLabel", text: "Edit Event")
    expect(page).to have_no_css(".tooltip")
    # a dialog still fading in ignores its close button
    expect(page).to have_css("#eventModal[data-shown='true']")
    accept_confirm { find("#eventModal .btn-close").click }
    # closed altogether: a dialog still closing opens nothing
    expect(page).to have_no_css("#eventModal[data-shown]", visible: :all)

    block("Yara Yellow", "Away").execute_script("this.focus()")
    expect(page).to have_css(".tooltip-inner", text: "Away · 9:00am – 12:00pm · Lecture")
    press_key(:tab)
    expect(focused("getAttribute('aria-label')")).to start_with("Open hours")
    page.driver.browser.action.key_down(:shift).send_keys(:tab).key_up(:shift).perform
    expect(focused("getAttribute('aria-label')")).to start_with("Away")
    press_key(:enter)
    expect(page).to have_css("#eventModalLabel", text: "Edit Unavailability")
  end

  it "leaves the weekend out when it is hidden", js: true do
    away(yara, at(9, 20), at(12, 20))
    open_staff_view
    expect(page).to have_css("#calendar .staff-day", count: 7)

    click_button "Hide Weekends"

    expect(page).to have_css("#calendar .staff-day", count: 5)
    expect(heads.first).to eq("Mon 3/15")
    expect(block("Yara Yellow", "Away")).to be_visible
    # an option that changes draws the view anew: its tooltips and its measuring stay
    block("Yara Yellow", "Away").execute_script("this.focus()")
    expect(page).to have_css(".tooltip-inner", text: "Away · 9:00am")
    page.current_window.resize_to(800, 900)
    expect(page).to have_css("#calendar .staff-view[data-scrolls]")

    click_button "Show Weekends"
    expect(page).to have_css("#calendar .staff-day", count: 7)
  end

  it "puts events without anybody first and those of people not on the staff list last", js: true do
    shift("Empty desk", 9)
    shift("Guest visit", 9, create(:user, name: "Vic Volunteer"))
    open_staff_view

    expect(names).to eq(["Nobody assigned", "Ada Admin", "Dana Dark", "Yara Yellow", "Not on the staff list"])
    expect(block("Nobody assigned", "Empty desk")).to be_visible
    expect(block("Not on the staff list", "Guest visit")["aria-label"]).to include("Vic Volunteer")
  end

  it "keeps the header and the names in sight with many people", js: true do
    36.times { |i| staff_with("Person #{(65 + (i % 26)).chr}#{i} Manyfold", "#777777") }
    open_staff_view
    expect(page).to have_css("#calendar .staff-view tbody th", count: 39)
    expect(table.evaluate_script("this.scrollHeight <= this.clientHeight")).to be(true)
    # the calendar is as tall as its rows, so the page scrolls them and nothing lies over what follows
    past_the_end = <<~JS
      return document.querySelector('#calendar .staff-view').getBoundingClientRect().bottom -
        document.querySelector('#calendar').getBoundingClientRect().bottom
    JS
    expect(page.execute_script(past_the_end)).to be <= 1

    last_row = find("#calendar .staff-view tbody tr:last-child")
    last_row.execute_script("this.scrollIntoView({ block: 'end', behavior: 'instant' })")

    head = box(find("#calendar .staff-view thead .staff-corner"))
    expect(head[0]).to be_between(-1, 1)
  end

  it "scrolls sideways in a narrower window, the names staying at the left", js: true do
    page.current_window.resize_to(800, 900)
    open_staff_view
    expect(page).to have_css("#calendar .staff-view[data-scrolls]")
    _, _, left = box(person_row("Yara Yellow").find("th"))

    table.execute_script("this.scrollLeft = 80")

    expect(box(person_row("Yara Yellow").find("th"))[2]).to be_within(1).of(left)
    expect(table.evaluate_script("this.scrollLeft")).to eq(80)
  end

  it "shows the colour only where not three letters of a title fit", js: true do
    shift("Desk", 9, dana)
    open_staff_view

    narrow = block("Dana Dark", "Desk")
    expect(narrow["data-bare"]).to eq("")
    expect(narrow.text).to eq("")
    page.current_window.resize_to(2600, 1100)
    visit admin_calendar_index_path(date: "2027-03-16", view: "staff")
    staff_table_drawn
    wide = block("Dana Dark", "Desk")
    expect(wide["data-bare"]).to be_nil
    expect(wide.text).to eq("Desk")
  end

  it "writes the title in the block, on as many lines as it takes", js: true do
    page.current_window.resize_to(1900, 1100)
    shift("Unclaimed front desk shift", 9, hours: 3)
    open_staff_view

    title = block("Nobody assigned", "Unclaimed").find(".staff-title", text: "Unclaimed front desk shift")
    one_line = title.evaluate_script("parseFloat(getComputedStyle(this).lineHeight)")
    expect(title.evaluate_script("this.clientHeight")).to be >= 2 * one_line.floor
  end

  it "gives a block the colour of its row, also when others are on the event", js: true do
    open_staff_view

    edge = ->(name) { block(name, "Laser class").evaluate_script("getComputedStyle(this).borderLeftColor") }
    expect(edge.call("Yara Yellow")).to eq("rgb(255, 215, 0)")
    expect(edge.call("Dana Dark")).to eq("rgb(27, 20, 100)")
  end

  it "shows the warning sign of a narrow block whole", js: true do
    shift("Quick check", 10, yara, hours: 0.5)
    open_staff_view

    narrow = block("Yara Yellow", "Quick check")
    expect(narrow["data-bare"]).to eq("")
    sign = narrow.find(".staff-clash", visible: :all)
    expect(narrow.evaluate_script("this.getBoundingClientRect().width"))
      .to be < sign.evaluate_script("this.getBoundingClientRect().width")
    expect(whole(sign)).to eq([true] * 4)
    expect(whole(block("Yara Yellow", "Open hours").find(".staff-clash"))).to eq([true] * 4)
  end

  it "shows the warning sign of a narrow block whole beside a mark", js: true do
    shift("Last hour", 21, dana)
    away(dana, 21, 23, title: "Train")
    page.current_window.resize_to(1280, 900)
    open_staff_view

    expect(day_cell("Dana Dark")).to have_css(".staff-out[data-edge='after']")
    sign = block("Dana Dark", "Last hour").find(".staff-clash", visible: :all)
    sign.evaluate_script("this.scrollIntoView({ block: 'center', behavior: 'instant' })")
    expect(whole(sign)).to eq([true] * 4)
  end

  # Whether what is drawn near each corner of a sign is the sign: nothing cuts or covers it.
  def whole(sign)
    sign.evaluate_script(<<~JS)
      (() => {
        const box = this.getBoundingClientRect();
        return [[2, 2], [box.width - 2, 2], [2, box.height - 2], [box.width - 2, box.height - 2]]
          .map(([x, y]) => this.contains(document.elementFromPoint(box.left + x, box.top + y)));
      })()
    JS
  end

  # The view of a day is the form a narrow window takes.
  it "has one day at a time in the view of a day", js: true do
    page.current_window.resize_to(390, 844)
    open_calendar(view: "staffday")
    staff_table_drawn

    expect(page).to have_css("#calendar .staff-day", count: 1)
    expect(person_row("Ada Admin")).to have_text("free all day")
    find(".calendar-phone-filters").click
    expect(page).to have_css("#calendar_filters.collapse.show")
    click_button "Publish This Day's Drafts"
    expect(page).to have_css("#checkbox_container [data-question]", exact_text: "Publish 1 draft?")
  end

  it "has no button below 768 px", js: true do
    page.current_window.resize_to(390, 844)
    open_calendar

    expect(page).to have_css(".calendar-phone-head")
    expect(page).to have_no_css("#calendar .fc-staffWeek-button")
    expect(page).to have_no_css(".calendar-phone-views button", text: "Staff")
  end

  it "is in French on a French page", js: true do
    log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-16", view: "staff", locale: "fr"))
    wait_for_admin_calendar_scripts

    expect(page).to have_css("#calendar .staff-view tbody th", count: 3)
    loaded
    expect(staff_button.text).to eq("Personnel")
    expect(person_row("Ada Admin")).to have_text("libre toute la semaine")
    expect(block("Dana Dark", "Build shift")["aria-label"]).to end_with("brouillon")
    expect(page).to have_css("#calendar .staff-day", text: "mar. 16/03")
  end

  it "is not offered in the old look", js: true do
    NewLook.new(:calendar).choose(admin, false)
    open_calendar(view: "staff")

    expect(page).to have_css("#calendar .fc-timeGridWeek-view")
    expect(page).to have_no_css("#calendar .fc-staffWeek-button")
  end

  %w[light dark].each do |theme|
    it "has a hatching that stands out from a free cell and no accessibility violations, in the #{theme} theme",
       js: true do
      shift("Empty desk", 9)
      shift_elsewhere(admin, 9, 11)
      open_staff_view
      reload_in_theme(theme)
      expect(page).to have_css("#calendar .staff-view tbody th", count: 4)
      loaded

      expect(contrast_of_hatching).to be >= 3
      expect(contrast_of_text(block("Ada Admin", "Brunsfield"))).to be >= 4.5
      block("Dana Dark", "Laser class").execute_script("this.focus()")
      audit_accessibility("the staff view")
    end
  end

  # A block's words against its fill (WCAG 1.4.3). The fill is a mix, so a canvas says which colour it is.
  def contrast_of_text(element)
    element.evaluate_script(<<~JS)
      (() => {
        const paint = document.createElement("canvas").getContext("2d", { willReadFrequently: true });
        const light = (colour) => {
          paint.fillStyle = colour;
          paint.fillRect(0, 0, 1, 1);
          const [r, g, b] = [...paint.getImageData(0, 0, 1, 1).data].slice(0, 3).map((n) => n / 255)
            .map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
          return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        };
        const style = getComputedStyle(this);
        const [low, high] = [light(style.color), light(style.backgroundColor)].sort((a, b) => a - b);
        return (high + 0.05) / (low + 0.05);
      })()
    JS
  end

  # The stripe of an absence against the fill of a free cell (WCAG 1.4.11).
  def contrast_of_hatching
    block("Yara Yellow", "Away").evaluate_script(<<~JS)
      (() => {
        const light = (text) => {
          const [r, g, b] = text.match(/[\\d.]+/g).slice(0, 3).map((n) => Number(n) / 255)
            .map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
          return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        };
        const stripe = getComputedStyle(this).backgroundImage.match(/rgba?\\([^)]*\\)/)[0];
        const [low, high] = [light(stripe), light(getComputedStyle(this.closest("td")).backgroundColor)].sort((a, b) => a - b);
        return (high + 0.05) / (low + 0.05);
      })()
    JS
  end
end
