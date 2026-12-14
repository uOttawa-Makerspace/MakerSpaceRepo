# frozen_string_literal: true

require "rails_helper"

# Every stylesheet is compiled into one bundle, so a rule written for one page
# reaches every page unless it is scoped. These pin, as computed styles, that
# the report generator's and the key pages' print and tab rules stay on those
# pages.
RSpec.describe "Page-scoped styles", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }

  def style_of(selector, property)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json}))[#{property.to_json}]")
  end

  def footer_display_in_print
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "print")
    style_of("footer", "display")
  ensure
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: "")
  end

  describe "printing" do
    it "keeps the footer on a page other than the report generator and the key pages" do
      log_in_as(admin, to: user_path(admin.username))
      expect(page).to have_css("footer")
      expect(footer_display_in_print).to eq("block")
    end

    it "leaves the footer out of the printed report generator page" do
      log_in_as(admin, to: admin_report_generator_index_path)
      expect(page).to have_css("footer")
      expect(footer_display_in_print).to eq("none")
    end

    it "leaves the footer out of a printed key page" do
      space = create(:space)
      holder = create(:user, :staff)
      key = create(:key, :regular_key_type, :held_status, space:, user: holder, supervisor: admin)
      log_in_as(admin, to: admin_key_path(key))
      expect(page).to have_css("footer")
      expect(footer_display_in_print).to eq("none")
    end
  end

  describe "the active tab" do
    it "keeps the report generator's grey active tab on its reports" do
      create(:space, name: "Makerspace")
      log_in_as(admin, to: admin_report_generator_index_path(report_type: "frequent_visitors"))
      expect(page).to have_css("#frequent_visitors_tabs .nav-link.active")
      expect(style_of("#frequent_visitors_tabs .nav-link.active", "backgroundColor")).to eq("rgb(231, 231, 231)")
    end

    it "gives a tab bar on another page Bootstrap's active tab colour" do
      log_in_as(admin, to: user_path(admin.username))
      page.driver.browser.manage.add_cookie(name: "theme", value: "light", path: "/")
      visit user_path(admin.username)
      expect(page).to have_css("#home-tab.active")
      expect(style_of("#home-tab", "backgroundColor")).to eq("rgb(255, 255, 255)")
    end
  end
end
