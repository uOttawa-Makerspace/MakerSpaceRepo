# frozen_string_literal: true

require "rails_helper"

# The line above the admin calendar that turns its new look on and off for the person (_new_look_line.html.erb).
RSpec.describe "Turning the new look of the admin calendar on and off", type: :system, skip_bullet: true do
  include_context "with the calendar of a space"

  before { away(admin, at(9, 23), at(12, 23)) }

  def address = Rack::Utils.parse_query(URI.parse(page.current_url).query)

  def line = find("[data-new-look-line]")

  it "keeps the week and the filters that were on the screen, there and back" do
    open_calendar
    find("#calendar .fc-next-button").click
    uncheck "checkbox-all-events", allow_label_click: true
    expect(page).to have_current_path(/date=2027-03-21/)
    expect(page).to have_current_path(/hidden_staff_events=/)
    shown = address

    line.click_button "Try the new calendar"

    expect(page).to have_css("#admin_calendar.new-look .away-button")
    expect(line).to have_text("You are using the new calendar. The old one stays until February 28.")
    expect(line).to have_no_text("This browser is too old")
    expect(address).to eq(shown)
    expect(page).to have_css("#calendar .fc-timegrid-col[data-date='2027-03-23']")

    wait_for_admin_calendar_scripts
    line.click_button "Back to the old calendar"

    expect(line).to have_text("There is a new calendar.")
    expect(page).to have_no_css("#admin_calendar.new-look")
    expect(address).to eq(shown)
  end

  it "works when the page's scripts do not run" do
    open_calendar

    without_scripts do
      visit admin_calendar_index_path(date: "2027-03-23", view: "month")
      line.click_button "Try the new calendar"

      expect(line).to have_text("You are using the new calendar.")
      expect(address).to eq("date" => "2027-03-23", "view" => "month")
      expect(NewLook.new(:calendar).on_for?(admin)).to be(true)
    end
  end

  [[1280, 800], [390, 844]].each do |width, height|
    it "says why a choice was refused where the line was, inside the window of #{width}px" do
      NewLook.new(:calendar).choose(admin, true)
      page.current_window.resize_to(width, height)
      open_calendar
      NewLook.new(:calendar).everyone = "on"

      line.find("button").click
      wait_for_admin_calendar_scripts

      message = find("[data-new-look-refused]", text: "An admin has decided this for everyone")
      expect(page).to have_no_css("[data-new-look-line]")
      top, bottom = box(message)
      expect(top).to be >= 0
      expect(bottom).to be <= page.evaluate_script("window.innerHeight")
    end
  end

  [[390, 660], [320, 568]].each do |width, height|
    it "says it in French inside a window of #{width} by #{height}" do
      NewLook.new(:calendar).choose(admin, true)
      page.current_window.resize_to(width, height)
      log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-23", locale: "fr"))
      wait_for_admin_calendar_scripts
      NewLook.new(:calendar).everyone = "on"

      line.find("button").click
      wait_for_admin_calendar_scripts

      # the page scrolls to it smoothly
      reason = "Un administrateur a décidé pour tout le monde"
      expect(page).to have_css("[data-new-look-refused]", text: reason) { |message|
        top, bottom = box(message)
        top >= 0 && bottom <= page.evaluate_script("window.innerHeight")
      }
    end
  end

  it "opens the list of differences from the keyboard" do
    open_calendar
    expect(line).to have_no_text("Drafts have a dashed frame.")

    line.find("summary", text: "What is different?").send_keys(:enter)

    expect(line).to have_text("Events use the whole width of their day.")
    expect(line).to have_text("Drafts have a dashed frame.")
  end

  it "fits a phone, with the short way back" do
    page.current_window.resize_to(390, 844)
    open_calendar

    expect(line).to have_no_text("Try it now")
    line.click_button "Try the new calendar"
    expect(line).to have_css("button", text: "Back to the old", exact_text: true)
    expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= 390
  end

  %w[light dark].each do |theme|
    it "reads well and passes the accessibility rules in the #{theme} theme" do
      open_calendar
      reload_in_theme(theme)

      ["Try the new calendar", "Back to the old calendar"].each do |button|
        line.find("summary").click
        wait_for_page_settled
        expect(page).to be_axe_clean.within("[data-new-look-line]").according_to(*AxeAudit::TAGS)
        line.click_button(button)
        wait_for_admin_calendar_scripts
      end
    end
  end
end
