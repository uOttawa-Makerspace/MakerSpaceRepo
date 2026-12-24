# frozen_string_literal: true

require "rails_helper"

# TableComponent in a browser: what a person does with a table that is wider than the screen.
RSpec.describe "A table wider than the screen", type: :system do
  let(:space) { create(:space, name: "Makerspace") }
  let(:admin) { create(:user, :admin, name: "Alex Admin", space_id: space.id) }

  before { log_in_as(admin) }

  def box = find(".table-scroll", match: :first)

  def scrolled(selector) = page.evaluate_script("document.querySelector(arguments[0]).scrollLeft", selector)

  # The short form is part of each printer's name, the first column of the table.
  def printer_usage(short_form: "S5")
    printer_type = create(:printer_type, name: "Ultimaker S5 Pro Bundle", short_form: short_form)
    member = create(:user, :regular_user, name: "Crawl Member", username: "crawlmember00001")
    create(:printer, printer_type: printer_type, number: "01").assign_to!(member)
    visit staff_printers_updates_printers_path
    wait_for_built_page
  end

  # Whether the last entry of the open menu is hit where it is drawn: nothing is scrolled to reach it.
  def last_entry_tappable?
    page.evaluate_script(<<~JS)
      (function () {
        var entries = document.querySelectorAll(".dropdown-menu.show .dropdown-item");
        var last = entries[entries.length - 1];
        var r = last.getBoundingClientRect();
        return last.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2));
      })()
    JS
  end

  # The pixels between the bottom of the first element and the top of the second.
  def space_between(above, below)
    page.evaluate_script(<<~JS, find(above), find(below))
      Math.round(arguments[1].getBoundingClientRect().top - arguments[0].getBoundingClientRect().bottom)
    JS
  end

  it "keeps the space above the membership tiers and the admin training sessions" do
    create(:membership_tier)
    visit admin_memberships_path
    wait_for_built_page
    expect(space_between(".container h1", ".table-scroll table")).to eq(24)

    visit admin_training_sessions_path
    wait_for_built_page
    expect(space_between("form.row", ".table-scroll table")).to eq(16)
  end

  it "keeps the space below the trainings table" do
    create(:training, spaces: [space])
    visit admin_trainings_path
    wait_for_built_page

    expect(page).to have_css("table#trainings-table.dataTable")
    expect(find("#trainings-table").evaluate_script("getComputedStyle(this).marginBottom")).to eq("48px")
  end

  it "is a named region that the keyboard scrolls on a phone" do
    on_phone do
      printer_usage

      region = ".table-scroll[role='region'][tabindex='0']"
      expect(page).to have_css("#{region}[aria-label='Ultimaker S5 Pro Bundle printers']")
      box.send_keys(:arrow_right)
      wait_until("the box did not scroll") { scrolled(".table-scroll").positive? }
      expect(page.evaluate_script("window.scrollX")).to eq(0)
      expect(crossing_elements).to eq([])
    end
  end

  it "opens a row's menu without the box growing, its last entry ready to tap" do
    on_phone do
      printer_usage
      scroll_to(find_button("Maintenance"), align: :top)
      click_button "Maintenance"

      expect(page).to have_css(".table-scroll .dropdown-menu.show")
      wait_until("the last entry cannot be tapped where it is") { last_entry_tappable? }
      expect(page.evaluate_script(<<~JS)).to be(true)
        (function (box) { return box.scrollHeight <= box.clientHeight; })(document.querySelector(".table-scroll"))
      JS
    end
  end

  it "leaves a table wider than its box as it is from 1200px: no scrolling box, region or tab stop" do
    printer_usage(short_form: "x" * 300)
    page.current_window.resize_to(1200, 900)
    wait_until("1200px wide") { page.evaluate_script("window.innerWidth") == 1200 }

    expect(page.evaluate_script(<<~JS)).to eq([true, "visible"])
      (function (box) {
        return [box.scrollWidth > box.clientWidth, getComputedStyle(box).overflowX];
      })(document.querySelector(".table-scroll"))
    JS
    expect(page).to have_no_css(".table-scroll[role], .table-scroll[tabindex], .table-scroll[aria-label]")
  ensure
    page.current_window.resize_to(*SYSTEM_WINDOW_SIZE)
  end

  it "still sorts inside the box on a phone" do
    %w[Zed Abe].each do |name|
      user = create(:user, :regular_user, name: "#{name} Member")
      LabSession.create!(user: user, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    end
    on_phone do
      visit new_staff_training_session_path
      wait_for_built_page
      names = -> { all("#staff-users-table td.user-name").map(&:text) }
      find("#staff-users-table th", text: "Name").find("button").click

      expect(names.call).to eq(["Abe Member", "Zed Member"])
      find("#staff-users-table th", text: "Name").find("button").click
      expect(names.call).to eq(["Zed Member", "Abe Member"])
    end
  end

  it "scrolls the table of a DataTables list and leaves its search box in place" do
    create(:training, name_en: "Introduction to Additive Manufacturing", spaces: [space])
    on_phone do
      visit admin_trainings_path
      wait_for_built_page

      cell = ".dt-layout-table > [role='region']"
      expect(page).to have_css("#{cell}[aria-label='Trainings'] > table#trainings-table")
      expect(page).to have_no_css(".table-scroll[role]")
      find(cell).send_keys(:arrow_right)
      wait_until("the cell did not scroll") { scrolled(cell).positive? }
      expect(scrolled(".table-scroll")).to eq(0)
      expect(find(".dt-search input").evaluate_script("this.getBoundingClientRect().right")).to be <= PhoneCheck::WIDTH
    end
  end

  it "prints the whole table, not the box's visible part" do
    on_phone do
      printer_usage
      page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "print")

      overflow = page.evaluate_script("getComputedStyle(document.querySelector('.table-scroll')).overflowX")
      expect(overflow).to eq("visible")
    ensure
      page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "")
    end
  end
end
