# frozen_string_literal: true

require "rails_helper"

# In the new look, the week view of the admin calendar counts who is away: a narrow bar at the start of each day,
# cut where the people change, and a count in the all-day row. Each piece lists who (away_events.js,
# away_list_controller.ts).
RSpec.describe "The away bar of the admin calendar", type: :system, skip_bullet: true do
  include_context "with the new look of the admin calendar"

  let!(:yara) { staff_with("Yara Yellow", "#ffd700") }
  let!(:dana) { staff_with("Dana Dark", "#1b1464") }

  def piece(name) = find("#calendar .away-button[aria-label='#{name}']")

  def numbers = tuesday.all(".away-button").map(&:text)

  def open_list = find(".away-list:popover-open")

  def focused_attribute(name) = page.evaluate_script("document.activeElement.getAttribute('#{name}')")

  def tap_on(element)
    top, bottom, left, right = box(element)
    middle = { x: (left + right) / 2, y: (top + bottom) / 2 }
    page.driver.browser.execute_cdp("Input.dispatchTouchEvent", type: "touchStart", touchPoints: [middle])
    page.driver.browser.execute_cdp("Input.dispatchTouchEvent", type: "touchEnd", touchPoints: [])
  end

  context "with two people away" do
    before do
      away(yara, 9, 12)
      away(yara, 10, 11, title: "Office hour")
      away(dana, 10, 14, title: "Clinic")
    end

    it "shows how many people are away in each piece, counting a person once", js: true do
      open_calendar

      expect(tuesday).to have_css(".away-button", count: 3)
      expect(numbers).to eq(%w[1 2 1])
      expect(piece("2 people away on Tuesday, 10:00am to 12:00pm").text).to eq("2")
      expect(tuesday.find(".away-piece", match: :first).evaluate_script("this.offsetWidth")).to eq(28)
      expect(page).to have_no_css("#calendar .fc-timegrid-event", text: "Lecture")
    end

    it "lists who for a resting mouse, stays while it is in the list and closes when it leaves", js: true do
      open_calendar
      button = piece("2 people away on Tuesday, 10:00am to 12:00pm")
      button.hover

      list = open_list
      expect(list).to have_css(".away-heading", text: "Away, 10:00am to 12:00pm")
      expect(list).to have_css("li", count: 2)
      expect(list).to have_css(".away-row", count: 3)
      expect(list).to have_css(".away-row", text: /Yara Yellow\s+9:00am – 12:00pm\s+Lecture/)
      expect(list).to have_css(".away-row", text: /Dana Dark\s+10:00am – 2:00pm\s+Clinic/)
      expect(button["aria-expanded"]).to eq("true")
      backdrop = list.evaluate_script("getComputedStyle(this, '::backdrop').backgroundColor")
      expect(backdrop).to eq("rgba(0, 0, 0, 0)")
      list.find(".away-row", text: "Clinic").hover
      expect(page).to have_css(".away-list:popover-open")

      find("#calendar .fc-toolbar-title").hover
      expect(page).to have_no_css(".away-list:popover-open")
      expect(button["aria-expanded"]).to eq("false")
    end

    it "is passed by the keyboard piece by piece; a key opens a list and Escape returns to the piece", js: true do
      open_calendar
      piece("1 person away on Tuesday, 9:00am to 10:00am").execute_script("this.focus()")
      press_key(:tab)
      expect(focused_attribute("aria-label")).to eq("2 people away on Tuesday, 10:00am to 12:00pm")
      expect(page).to have_no_css(".away-list:popover-open")

      press_key(:enter)
      expect(page).to have_css(".away-list:popover-open")
      expect(focused_attribute("class")).to eq("away-row")
      press_key(:escape)
      expect(page).to have_no_css(".away-list:popover-open")
      expect(focused_attribute("aria-label")).to eq("2 people away on Tuesday, 10:00am to 12:00pm")

      press_key(:space)
      expect(page).to have_css(".away-list:popover-open")
      press_key(:enter)
      expect(page).to have_css("#eventModal.show")
      expect(find("#title", visible: :all).value).to eq("Lecture")
      expect(page).to have_no_css(".away-list:popover-open")
    end

    it "opens on a press, closes on a press elsewhere, and opens the dialog from a row", js: true do
      open_calendar
      piece("1 person away on Tuesday, 12:00pm to 2:00pm").click
      expect(open_list).to have_css(".away-row", count: 1)

      find("#calendar .fc-toolbar-title").click
      expect(page).to have_no_css(".away-list:popover-open")

      piece("1 person away on Tuesday, 12:00pm to 2:00pm").click
      open_list.find("button.away-row", text: "Clinic").click

      expect(page).to have_css("#eventModalLabel", text: "Edit Unavailability")
      expect(find("#title", visible: :all).value).to eq("Clinic")
      expect(page).to have_no_css(".away-list:popover-open")
    end

    it "deletes the entry opened from a row: the day it names is the entry's own", js: true do
      open_calendar
      piece("1 person away on Tuesday, 12:00pm to 2:00pm").click
      open_list.find("button.away-row", text: "Clinic").click
      expect(page).to have_css("#eventModalLabel", text: "Edit Unavailability")

      click_button "Delete"
      click_button "This event"

      expect_flash("Unavailability deleted.")
      expect(StaffUnavailability.pluck(:title)).to contain_exactly("Lecture", "Office hour")
    end

    it "opens and closes by touch", js: true do
      open_calendar
      tap_on(piece("1 person away on Tuesday, 12:00pm to 2:00pm"))
      expect(page).to have_css(".away-list:popover-open")

      tap_on(find("#calendar .fc-toolbar-title"))
      expect(page).to have_no_css(".away-list:popover-open")
    end

    it "keeps the list beside the piece in a narrow window, so a press picks no row", js: true do
      page.driver.browser.manage.window.resize_to(390, 900)
      open_calendar
      button = piece("2 people away on Tuesday, 10:00am to 12:00pm")
      button.click

      expect(open_list).to have_css(".away-row", count: 3)
      expect(page).to have_no_css("#eventModal.show")
      _, _, left, right = box(open_list)
      _, _, button_left, button_right = box(button)
      expect(left >= button_right - 1 || right <= button_left + 1).to be(true)
      expect(left).to be >= 0
      expect(right).to be <= page.evaluate_script("document.documentElement.clientWidth")
    end

    it "counts only the staff ticked", js: true do
      open_calendar
      expect(tuesday).to have_css(".away-button", count: 3)

      uncheck "checkbox-#{dana.id}", allow_label_click: true

      expect(tuesday).to have_css(".away-button", count: 1)
      expect(piece("1 person away on Tuesday, 9:00am to 12:00pm").text).to eq("1")
    end

    it "draws them one by one in the month view and counts them again in the week view", js: true do
      open_calendar

      find("#calendar .fc-dayGridMonth-button").click
      expect(page).to have_css("#calendar .fc-dayGridMonth-view .unavailability", count: 3)
      expect(page).to have_no_css("#calendar .away-button")

      find("#calendar .fc-timeGridWeek-button").click
      expect(page).to have_css("#calendar .away-button", count: 3)
      expect(page).to have_no_css("#calendar .fc-timegrid-event.unavailability")
    end

    # Down the bar, or sideways without leaving it.
    [[0, 60], [12, 10]].each do |by|
      it "still lets a time be chosen by dragging over the bar by #{by.join(' and ')} pixels", js: true do
        open_calendar
        top, _, left, = box(piece("1 person away on Tuesday, 12:00pm to 2:00pm"))
        drag([left + 6, top + 10], by)

        expect(page).to have_css("#eventModal.show")
        expect(page).to have_no_css(".away-list:popover-open")
        expect(find("#start_time_field").value).to start_with("2027-03-16T")
      end
    end

    it "has no accessibility violations, with a list open too", js: true do
      away(yara, at(0), at(0, 17), title: "Holiday")
      open_calendar
      expect(page).to have_css("#calendar .fc-daygrid-body .away-button")
      audit_accessibility("the week")

      piece("1 person away on Tuesday, 7:00am to 10:00am").click
      expect(page).to have_css(".away-list:popover-open")
      audit_accessibility("a list open")
    end
  end

  # The box of the digits drawn, or nil when none is.
  def number_box(button)
    button.evaluate_script(<<~JS)
      (() => {
        const range = document.createRange()
        range.selectNodeContents(this)
        const r = range.getBoundingClientRect()
        return r.height > 0.5 && r.width > 0.5 ? [r.top, r.bottom, r.left, r.right] : null
      })()
    JS
  end

  # Each piece as drawn, down to where the next one covers it, and the box of its number.
  def drawn_pieces
    boxes = tuesday.all(".away-button").map do |button|
      [box(button.find(:xpath, "ancestor::div[contains(@class, 'away-piece')]")), number_box(button)]
    end
    boxes.each_with_index.map do |((top, bottom, left, right), number), i|
      following = boxes.dig(i + 1, 0, 0)
      { top: top, bottom: [bottom, following || bottom].min, middle: (left + right) / 2, number: number }
    end
  end

  def back_to_back(hour, minutes)
    over = at(hour) + minutes.minutes
    away(yara, at(hour), over)
    away(dana, over, at(hour + 1))
  end

  it "keeps each number inside its piece, and shows colour alone where a piece is too short", js: true do
    [[9, 10], [11, 15], [13, 20], [15, 30]].each { |hour, minutes| back_to_back(hour, minutes) }
    open_calendar

    expect(tuesday).to have_css(".away-button", count: 8)
    pieces = drawn_pieces
    pieces.filter { |piece| piece[:number] }.each do |piece|
      expect(piece[:number][0]).to be >= piece[:top] - 0.5
      expect(piece[:number][1]).to be <= piece[:bottom] + 0.5
      expect((piece[:number][2] + piece[:number][3]) / 2).to be_within(1.5).of(piece[:middle])
    end
    expect(pieces.map { |piece| !piece[:number].nil? }).to eq([false, true, true, true, true, true, true, true])
    expect(pieces.first[:bottom] - pieces.first[:top]).to be_between(6, 10)
    # where the piece starts, not in its middle
    expect(pieces.second[:number][0] - pieces.second[:top]).to be < 8

    short = tuesday.all(".away-button").first
    expect(short["aria-label"]).to eq("1 person away on Tuesday, 9:00am to 9:10am")
    short.click
    expect(open_list).to have_css(".away-row", text: "Yara Yellow")
  end

  def seven_people = [yara, dana] + %w[Ann Bob Cam Dee Eve].map { |name| staff_with("#{name} Longsurname", "#777777") }

  %w[light dark].each do |theme|
    it "has numbers that read on each tint, from one person away to seven, in the #{theme} theme", js: true do
      seven_people.each_with_index do |user, i|
        away(user, 8 + i, 17)
        away(user, at(0, 17), at(0, 18), title: "Holiday")
      end
      open_calendar
      reload_in_theme(theme)

      expect(tuesday).to have_css(".away-button", count: 7)
      expect(page).to have_css("#calendar .fc-daygrid-body .away-button", text: "7 away")
      all("#calendar .away-piece", count: 9).each do |piece|
        expect(contrasts(piece, ".away-button")).to all(be >= 4.5)
      end
    end
  end

  it "lists seven people without scrolling on a laptop, with the whole of each reason", js: true do
    page.driver.browser.manage.window.resize_to(1366, 800)
    seven_people.each { |user| away(user, 10, 12, title: "Class with a long title that goes on and on for a while") }
    away(yara, 10, 12, title: "Lab", description: nil)
    open_calendar
    piece("7 people away on Tuesday, 10:00am to 12:00pm").click

    list = open_list
    expect(list).to have_css("li", count: 7)
    expect(list.evaluate_script("this.scrollHeight <= this.clientHeight")).to be(true)
    row = list.first(".away-row", text: "long title")
    name = box(row.find(".away-name"))
    time = box(row.find(".away-time"))
    expect(time[0]).to be < name[1]
    expect(box(row)[3] - time[3]).to be < 8
    reason = row.find(".away-reason")
    expect(box(reason)[0]).to be >= name[1] - 1
    expect(reason.evaluate_script("this.scrollWidth <= this.clientWidth")).to be(true)
    short = list.first(".away-row", text: "Lab")
    expect(box(short.find(".away-reason"))[0]).to be >= box(short.find(".away-time"))[1] - 1
  end

  %w[light dark].each do |theme|
    it "has a reason that reads in a row, pointed at or not, in the #{theme} theme", js: true do
      away(yara, 10, 12)
      open_calendar
      reload_in_theme(theme)
      piece("1 person away on Tuesday, 10:00am to 12:00pm").click

      %w[.away-reason .away-time].each { |text| expect(contrasts(open_list, text)).to all(be >= 4.5) }
      row = open_list.find(".away-row")
      row.hover
      %w[.away-reason .away-time].each { |text| expect(contrasts(row, text)).to all(be >= 4.5) }
    end
  end

  it "counts those away all day in the bar, and in the all-day row with the same list", js: true do
    away(yara, at(0), at(0, 17), title: "Holiday")
    away(dana, at(0, 15), at(0, 18), title: "Holiday", description: "a long reason that needs a second line " * 3)
    away(admin, 9, 10)
    open_calendar

    expect(numbers).to eq(%w[2 3 2])
    button = piece("2 away on Tuesday, all day")
    expect(button.text).to eq("2 away")
    button.click
    expect(open_list).to have_css(".away-row", text: /All day\s+Holiday/, count: 1)
    expect(open_list).to have_css(".away-row", text: /Mar 15 – Mar 17\s+Holiday/, count: 1)
    expect(open_list.evaluate_script("this.scrollWidth <= this.clientWidth")).to be(true)
    press_key(:escape)
    expect(page).to have_no_css(".away-list:popover-open")

    button.execute_script("this.focus()")
    press_key(:enter)
    expect(page).to have_css(".away-list:popover-open")
    press_key(:enter)
    expect(page).to have_css("#eventModalLabel", text: "Edit Unavailability")
    expect(find("#title", visible: :all).value).to eq("Holiday")
  end

  it "says it in French on a French page", js: true do
    away(yara, 9, 12)
    open_calendar(locale: :fr)

    expect(tuesday.find(".away-button")["aria-label"]).to eq("1 personne absente mardi, de 9:00 à 12:00")
  end

  it "has no away bar for an admin with the new look off", js: true do
    NewLook.new(:calendar).choose(admin, false)
    away(yara, 9, 12)
    open_calendar

    expect(page).to have_css("#calendar .fc-timegrid-event.unavailability", text: "Yara Yellow")
    expect(page).to have_no_css("#calendar .away-button")
    expect(page).to have_no_css("#admin_calendar.new-look")
  end
end
