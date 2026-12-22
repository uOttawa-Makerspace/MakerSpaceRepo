# frozen_string_literal: true

require "rails_helper"

# TableComponent in a browser: what a person does with a table that is wider than the screen.
RSpec.describe "A table wider than the screen", type: :system do
  let(:space) { create(:space, name: "Makerspace") }
  let(:admin) { create(:user, :admin, name: "Alex Admin", space_id: space.id) }

  before { log_in_as(admin) }

  def box = find(".table-scroll", match: :first)

  def scrolled(selector) = page.evaluate_script("document.querySelector(arguments[0]).scrollLeft", selector)

  def printer_usage
    printer_type = create(:printer_type, name: "Ultimaker S5 Pro Bundle", short_form: "S5")
    member = create(:user, :regular_user, username: "crawlmember00001")
    create(:printer, printer_type: printer_type, number: "01").assign_to!(member)
    visit staff_printers_updates_printers_path
    wait_for_built_page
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

  it "shows the whole menu of a row outside the box" do
    on_phone do
      printer_usage
      click_button "Maintenance"

      expect(page).to have_css(".table-scroll .dropdown-menu.show")
      # what a tap on the last entry of the menu would reach
      reached = page.evaluate_script(<<~JS)
        (function () {
          var entries = document.querySelectorAll(".dropdown-menu.show .dropdown-item");
          var last = entries[entries.length - 1];
          last.scrollIntoView({ block: "center", inline: "nearest" });
          var r = last.getBoundingClientRect();
          return document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2) === last;
        })()
      JS
      expect(reached).to be(true)
    end
  end

  it "adds no region and no tab stop on a wide screen" do
    printer_usage

    expect(page).to have_css(".table-scroll")
    expect(page).to have_no_css(".table-scroll[role], .table-scroll[tabindex], .table-scroll[aria-label]")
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
      find("#staff-users-table th", text: "Name").find("span").click

      expect(names.call).to eq(["Abe Member", "Zed Member"])
      find("#staff-users-table th", text: "Name").find("span").click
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
