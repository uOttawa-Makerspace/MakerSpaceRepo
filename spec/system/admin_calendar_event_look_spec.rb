# frozen_string_literal: true

require "rails_helper"

# In the new look an event of the week view is a muted fill in its staff colours with a strong edge, and its title,
# time and first names on one line each (event_look.ts).
RSpec.describe "Events in the new look of the admin calendar", type: :system, skip_bullet: true do
  include_context "with the new look of the admin calendar"

  def style_of(element, property) = element.evaluate_script("getComputedStyle(this).#{property}")

  def lines(event) = event.all(".fc-event-title, .fc-event-time, .event-people")

  %w[light dark].each do |theme|
    it "reads on any staff colour in the #{theme} theme", js: true do
      white = staff_with("Wen White", "#ffffff")
      black = staff_with("Bo Black", "#000000")
      shift("White shift", 9, white)
      shift("Black shift", 11, black)
      shift("Mixed shift", 13, white, black)
      open_calendar
      reload_in_theme(theme)

      ["White shift", "Black shift", "Mixed shift"].each do |title|
        expect(contrasts(drawn_event(title), ".fc-event-title")).to all(be >= 4.5)
        # an edge that does not rest on the staff colour
        expect(style_of(drawn_event(title), "boxShadow")).to match(/\Argb\(\d+, \d+, \d+\) 0px 0px 0px 1px\z/)
      end
      # each of the two stripes is named at both its ends
      expect(contrasts(drawn_event("Mixed shift"), ".fc-event-title").size).to eq(4)
    end
  end

  it "has a strong edge in the staff colour, and a draft an outline, which the ring of the focus replaces", js: true do
    dana = staff_with("Dana Dark", "#1b1464")
    shift("Published shift", 9, dana)
    shift("Planned shift", 11, dana, draft: true)
    open_calendar

    published = drawn_event("Published shift")
    planned = drawn_event("Planned shift")
    expect(style_of(published, "borderLeftWidth")).to eq("4px")
    expect(style_of(published, "borderLeftColor")).to eq("rgb(27, 20, 100)")
    expect(style_of(published, "outlineStyle")).to eq("none")
    expect(style_of(planned, "outlineStyle")).to eq("dashed")
    expect(planned).to have_text("✎")

    published.execute_script("this.focus()")
    press_key(:tab)
    expect(page).to have_css("#calendar .fc-timegrid-event:focus-visible", text: "Planned shift")
    expect(style_of(planned, "outlineStyle")).to eq("solid")
  end

  it "names who is on an event once, also where its title is made of their names", js: true do
    yara = staff_with("Yara Yellow", "#ffd700")
    shift("Shift", 9, yara)
    shift("Desk", 11)
    open_calendar

    expect(lines(drawn_event("Yara")).map(&:text)).to eq(["Shift", "9:00 – 10:00", "Yara"])
    expect(lines(drawn_event("Desk")).map(&:text)).to eq(["Desk", "11:00 – 12:00", "Unassigned"])
    drawn_event("Yara").hover
    expect(page).to have_css(".tooltip", text: "Shift · 9:00 – 10:00 · Yara Yellow")

    visit admin_calendar_index_path(date: "2027-03-16", locale: :fr)
    expect(lines(drawn_event("Desk")).last.text).to eq("Non assigné")
  end

  # Where the text of a line starts, whatever room it has.
  def text_start(line)
    line.evaluate_script(<<~JS)
      (() => { const text = new Range(); text.selectNodeContents(this); return text.getBoundingClientRect().left })()
    JS
  end

  it "has its lines at the left, one under the other, with the title in the largest letters", js: true do
    shift("Desk", 9, admin)
    open_calendar

    title, time, people = lines(drawn_event("Desk")).to_a
    expect([title, time, people].map { |line| text_start(line) }.uniq.size).to eq(1)
    sizes = [title, time, people].map { |line| style_of(line, "fontSize").to_f }
    expect(sizes.first).to be > sizes.last
    expect(sizes[1]).to eq(sizes.last)
  end

  # The lines one can see; the others are cut away whole.
  def visible_lines(event)
    lines(event).reject { |line| style_of(line, "clipPath") == "inset(50%)" }.map(&:text)
  end

  # Waits for them: the calendar measures its hours again a moment after the text or the window has changed.
  def expect_visible_lines(title, expected)
    drawn_event(title) # once
    expect(page).to have_css("#calendar .fc-timegrid-event", text: title) { |event| visible_lines(event) == expected }
  end

  ["16px", "24px"].each do |size|
    it "shows as many lines as a short event has room for, and keeps all, with text of #{size}", js: true do
      shift("Handover", 8, admin, hours: 0.5)
      shift("Inventory", 9, admin, hours: 0.75)
      shift("Cleaning", 10, admin)
      open_calendar
      execute_script("document.documentElement.style.fontSize = '#{size}'; window.dispatchEvent(new Event('resize'))")

      expect_visible_lines("Inventory", ["Inventory", "9:00 – 9:45"])
      expect_visible_lines("Handover", ["Handover"]) # after the one that shows the new measures are in
      expect_visible_lines("Cleaning", ["Cleaning", "10:00 – 11:00", "Ada"])
      expect(lines(drawn_event("Handover")).map(&:text)).to eq(["Handover", "8:00 – 8:30", "Ada"])
      drawn_event("Handover").hover
      expect(page).to have_css(".tooltip", text: "Handover · 8:00 – 8:30 · Ada Admin")
    end
  end

  # The lines of an event that leave its box, or are not cut with an ellipsis.
  def lines_outside(event)
    top, bottom, left, right = box(event)
    lines(event).reject do |line|
      line_top, line_bottom, line_left, line_right = box(line)
      line_top >= top && line_bottom <= bottom && line_left >= left && line_right <= right &&
        style_of(line, "textOverflow") == "ellipsis" && style_of(line, "overflowX") == "hidden"
    end
  end

  it "keeps its three lines inside the box of an hour, on a crowded day, which it has more than half of", js: true do
    people = ["Yara Yellowstone", "Gina Greenfield", "Pia Pinkerton"].map { |name| staff_with(name, "#39b54a") }
    people.each { |user| away(user, 9, 15) }
    shift("A very long title for a team meeting that cannot fit on one line", 10, *people)
    shift("Other shift", 10, admin)
    open_calendar

    meeting = drawn_event("A very long title")
    other = drawn_event("Other shift")
    expect(meeting).to have_css(".event-people", text: "Yara, Gina, Pia")
    expect([meeting, other].flat_map { |event| lines_outside(event) }).to be_empty
    bar = box(tuesday.find(".away-piece", match: :first))
    expect(box([meeting, other].min_by { |event| box(event)[2] })[2]).to be >= bar[3]
    both = [meeting, other].sum { |event| event.evaluate_script("this.offsetWidth") }
    expect(both.to_f / tuesday.evaluate_script("this.offsetWidth")).to be > 0.7
  end
end
