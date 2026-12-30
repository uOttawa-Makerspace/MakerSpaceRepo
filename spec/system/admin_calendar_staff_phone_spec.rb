# frozen_string_literal: true

require "rails_helper"

# Below 768px the staff view of the admin calendar is one day: "Staff" in the phone's head, each name over its own bar.
# Tuesday, March 16, 2027.
RSpec.describe "The staff view of the admin calendar on a phone", type: :system, skip_bullet: true do
  include_context "with the new look of the admin calendar"
  include_context "with a phone to leave"

  let!(:yara) { staff_with("Yara Yellow", "#ffd700") }
  let!(:dana) { staff_with("Dana Dark", "#1b1464") }

  before do
    browser_today(Date.new(2027, 1, 6))
    shift("Build shift", 10, yara, hours: 3)
    away(dana, 9, 12, title: "Clinic")
    Event.update_all(description: nil)
  end

  def open_staff_phone(width: 390, height: 844, **params)
    as_a_phone(width:, height:)
    open_calendar(view: "staffday", **params)
    loaded
  end

  # Nothing is on its way, and the table is drawn: before that rows can move, and nothing is said to be free.
  def loaded
    expect(page).to have_css("#calendar .staff-view tbody th")
    expect(page).to have_css("[data-admin-calendar-target='loading']", visible: :hidden)
  end

  def row(name) = find("#calendar .staff-view tbody tr", text: name)

  def block(name, label) = row(name).find(".staff-block[aria-label*='#{label}']")

  def hour(label) = find("#calendar .staff-hours span", exact_text: label)

  def names = all("#calendar .staff-view tbody .staff-name").map(&:text)

  def column = find("#calendar .staff-day")["data-date"]

  # A finger on the middle of it, once it is in the window.
  def tap(element)
    element.execute_script("this.scrollIntoView({ block: 'center', behavior: 'instant' })")
    top, bottom, left, right = box(element)
    tap_at((left + right) / 2, (top + bottom) / 2)
  end

  # What of the view ends past the window's right edge.
  def outside_the_window
    page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".staff-view, .staff-view :is(th, .staff-person, .staff-name, .staff-total, .staff-track, .staff-key, .staff-hours span)")]
        .filter((el) => el.getClientRects().length &&
                        el.getBoundingClientRect().right > document.documentElement.clientWidth + 0.5)
        .map((el) => el.className || el.textContent.trim().slice(0, 30))
    JS
  end

  [[390, 844], [360, 640], [320, 640]].each do |width, height|
    it "is the third button of the head, each name over its bar, at #{width}x#{height}", js: true do
      as_a_phone(width:, height:)
      open_calendar
      expect(head.all(".calendar-phone-views button").map(&:text)).to eq(%w[Day List Staff])

      view_button("Staff").click
      loaded

      expect(view_button("Staff")["aria-pressed"]).to eq("true")
      expect(address_params).to eq("date" => "2027-03-16", "view" => "staffday")
      expect(column).to eq("2027-03-16")
      expect(names).to eq(["Ada Admin", "Dana Dark", "Yara Yellow"])
      expect(row("Ada Admin")).to have_text("free all day")
      expect(row("Yara Yellow").find(".staff-total").text).to eq("3 hrs")
      expect(find("#calendar .staff-legend")).to have_text("Empty means free")

      name = box(row("Yara Yellow").find(".staff-person"))
      track = box(row("Yara Yellow").find(".staff-track"))
      whole = box(table)
      expect(name[1]).to be <= track[0]
      expect(track[3] - track[2]).to be >= whole[3] - whole[2] - 2
      expect(box(row("Yara Yellow").find(".staff-total"))[3]).to be_within(10).of(whole[3])
      # the hours stand over the bars, once, where the blocks are
      expect(page).to have_css("#calendar .staff-hours", count: 1)
      expect(box(hour("10"))[1]).to be <= box(row("Ada Admin"))[0]
      expect(box(hour("10"))[2]).to be_within(2).of(box(block("Yara Yellow", "Build shift"))[2])
      expect(box(block("Yara Yellow", "Build shift")).then { |b| b[1] - b[0] }).to be >= 40
      expect(past_the_window).to eq([])
      expect(outside_the_window).to eq([])
    end
  end

  def table = find("#calendar .staff-view")

  it "keeps the marks at the edges beside the blocks, the hours true in every row", js: true do
    shifts_at_both_edges(yara, dana)
    open_staff_phone(width: 360, height: 640)

    [["Yara Yellow", "Dawn shift", "before"], ["Dana Dark", "Late shift", "after"]].each do |name, title, edge|
      mark = box(row(name).find(".staff-out[data-edge='#{edge}']"))
      drawn = block(name, title)
      expect(mark[3] - mark[2]).to be_within(0.5).of(24)
      expect(edge == "before" ? box(drawn)[2] - mark[3] : mark[2] - box(drawn)[3]).to be >= -0.5
      expect(reached?(drawn)).to be(true)
    end
    bars = names.map { |name| box(row(name).find(".staff-track")).values_at(2, 3) }
    expect(bars.uniq.size).to eq(1)
    head_of_day = find("#calendar .staff-day")
    expect(labels_off_their_lines(head_of_day, row("Ada Admin").find(".staff-track"))).to eq([])

    tap(block("Dana Dark", "Late shift"))
    expect(page).to have_css("#eventModalLabel", text: "Edit Event")
  end

  it "gives what shares a time room for a finger, and leaves the other rows", js: true do
    ["Desk", "Door"].each { |title| shift(title, 14, yara) }
    ["One", "Two", "Three"].each { |title| shift(title, 17, dana) }
    Event.update_all(description: nil)
    open_staff_phone
    height = ->(element) { box(element).then { |top, bottom| bottom - top } }

    ["Desk", "Door"].each { |title| expect(height.call(block("Yara Yellow", title))).to be >= 44 }
    ["One", "Two", "Three"].each { |title| expect(height.call(block("Dana Dark", title))).to be >= 24 }
    expect(height.call(row("Ada Admin").find(".staff-track"))).to be_within(0.5).of(44)
    expect(reached?(block("Dana Dark", "Two"))).to be(true)
  end

  it "shows a grey block's words at a tap and opens nothing", js: true do
    there = create(:event, space: create(:space, name: "Brunsfield"), title: "Desk there", event_type: "shift",
                           draft: false, description: nil, start_time: at(14), end_time: at(16))
    create(:event_assignment, event: there, user: dana)
    open_staff_phone

    tap(block("Dana Dark", "Brunsfield"))

    expect(page).to have_css(".tooltip", text: "Brunsfield · 2:00 – 4:00")
    after_the_touch
    expect(page).to have_no_css("body.modal-open")
  end

  it "opens nothing from a tap on a free place, nor from a swipe that starts on a block", js: true do
    open_staff_phone

    tap(row("Ada Admin").find(".staff-track"))
    after_the_touch
    expect(page).to have_no_css("body.modal-open")

    drawn = block("Yara Yellow", "Build shift")
    drawn.execute_script("this.scrollIntoView({ block: 'center', behavior: 'instant' })")
    top, bottom, left, right = box(drawn)
    down = (top + bottom) / 2
    touch("touchStart", (left + right) / 2, down)
    1.upto(5) { |step| touch("touchMove", ((left + right) / 2) - (step * 30), down) }
    touch("touchEnd")
    after_the_touch
    expect(page).to have_no_css("body.modal-open")
  end

  it "opens the staff week when the window widens after Staff was chosen on a phone", js: true do
    as_a_phone
    open_calendar
    view_button("Staff").click
    loaded

    as_a_phone(width: 1280)

    expect(page).to have_css("#calendar .fc-staffWeek-button.fc-button-active")
    expect(page).to have_css("#calendar .staff-day", count: 5)
  end

  it "asks once for the shifts in other spaces of a week, whatever day is shown", js: true do
    open_staff_phone
    asked = lambda do
      page.evaluate_script(
        "performance.getEntriesByType('resource').filter((e) => e.name.includes('events_elsewhere')).length"
      )
    end
    expect(asked.call).to eq(1)

    day_button("2027-03-18").click
    expect(page).to have_css("#calendar .staff-day[data-date='2027-03-18']")
    loaded
    expect(asked.call).to eq(1)

    head.find("button[data-calendar-phone-head-weeks-param='1']").click
    expect(page).to have_css("#calendar .staff-day[data-date='2027-03-25']")
    loaded
    expect(asked.call).to eq(2)
  end

  it "is read to a screen reader as a table, without axe findings", js: true do
    shifts_at_both_edges(yara, dana)
    open_staff_phone

    expect(page).to have_css("#calendar .staff-view table[role='table'] th[role='rowheader']", count: 3)
    expect(block("Dana Dark", "Clinic")["aria-label"]).to end_with("· Dana Dark")
    audit_accessibility("staff view, phone")
  end

  it "opens a block with one tap, and no tooltip stays over the dialog", js: true do
    open_staff_phone

    tap(block("Yara Yellow", "Build shift"))

    expect(page).to have_css("#eventModal.show")
    wait_for_page_settled
    expect(page).to have_no_css(".tooltip")
  end

  it "tells of what lies outside the hours from a tap on its mark", js: true do
    there = create(:event, space: create(:space, name: "Brunsfield"), title: "Desk there", event_type: "shift",
                           draft: false, description: nil, start_time: at(22), end_time: at(23))
    create(:event_assignment, event: there, user: dana)
    open_staff_phone
    mark = row("Dana Dark").find(".staff-out[data-edge='after']")
    expect(mark.evaluate_script("this.offsetWidth")).to be >= 20

    tap(mark)

    expect(page).to have_css(".tooltip", text: "Brunsfield · 10:00 – 11:00")
    expect(page).to have_no_css("#eventModal.show")
  end

  it "moves with the week's days and Today, and to the new day when one comes", js: true do
    open_staff_phone

    day_button("2027-03-20").click
    loaded
    expect(page).to have_css("#calendar .staff-day[data-date='2027-03-20']")
    expect(row("Yara Yellow")).to have_text("free all day")
    # the hours at the right are the week's, not the day's
    expect(row("Yara Yellow").find(".staff-total").text).to eq("3 hrs")

    head.find("button", exact_text: "Today").click
    loaded
    expect(page).to have_css("#calendar .staff-day[data-date='2027-01-06']")
    expect(address_params).to eq("view" => "staffday")

    look_again_at(Time.find_zone!("America/Toronto").local(2027, 1, 7, 8))
    expect(page).to have_css("#calendar .staff-day[data-date='2027-01-07']")
  end

  it "opens the form from the head's button for the day shown", js: true do
    open_staff_phone

    head.find("button", text: "+ Add").click

    expect(page).to have_css("#eventModal.show")
    expect(field_value("start_time_field")).to start_with("2027-03-16T09:00")
  end

  it "has the filters behind their button, and the shifts in other spaces", js: true do
    there = create(:event, space: create(:space, name: "Brunsfield"), title: "Desk there", event_type: "shift",
                           draft: false, start_time: at(14), end_time: at(16))
    create(:event_assignment, event: there, user: dana)
    open_staff_phone

    expect(block("Dana Dark", "Brunsfield")).to have_text("Brunsfield")
    find(".calendar-phone-filters").click
    expect(page).to have_css("#calendar_filters.collapse.show")
    find("#checkbox-events-#{dana.id}").click

    expect(row("Dana Dark")).to have_text("events hidden")
    expect(row("Dana Dark")).to have_no_css(".staff-block[aria-label*='Brunsfield']")
  end

  it "stays the staff view when the window narrows and widens", js: true do
    open_calendar(view: "staff")
    loaded
    expect(page).to have_css("#calendar .staff-day", count: 5)

    as_a_phone
    expect(page).to have_css("#calendar .staff-day", count: 1)
    expect(view_button("Staff")["aria-pressed"]).to eq("true")

    as_a_phone(width: 1280)
    expect(page).to have_css("#calendar .fc-staffWeek-button.fc-button-active")
    expect(page).to have_css("#calendar .staff-day", count: 5)
    expect(address_params).to eq("date" => "2027-03-16", "view" => "staff")
  end

  it "keeps inside 320px in French, and with 32px text", js: true do
    staff_with("Jean-Philippe Bartholomew-Vandersteen", "#4aa8e8")
    open_staff_phone(width: 320, height: 640, locale: "fr")
    expect(view_button("Personnel")["aria-pressed"]).to eq("true")
    expect(past_the_window).to eq([])
    expect(outside_the_window).to eq([])

    page.execute_script("document.documentElement.style.fontSize = '32px'")

    expect(past_the_window).to eq([])
    expect(outside_the_window).to eq([])
    person = row("Yara Yellow")
    expect(box(person.find(".staff-person"))[1]).to be <= box(person.find(".staff-track"))[0]
  end

  it "takes a long staff list, upright and on its side", js: true do
    78.times { |i| staff_with("Person #{i} Manyfold", "#777777") }
    open_staff_phone
    expect(page).to have_css("#calendar .staff-view tbody th", count: 81)
    expect(outside_the_window).to eq([])

    as_a_phone(width: 667, height: 375)
    expect(outside_the_window).to eq([])
    expect(past_the_window).to eq([])
    # the hours stay in sight at the foot of the list
    row("Yara Yellow").execute_script("this.scrollIntoView({ block: 'end', behavior: 'instant' })")
    expect(box(hour("10"))[0]).to be_between(0, 60)
  end
end
