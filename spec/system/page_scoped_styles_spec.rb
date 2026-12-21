# frozen_string_literal: true

require "rails_helper"

# Every stylesheet is compiled into one bundle, so a rule written for one page
# reaches every page unless it is scoped. These pin, as computed styles, that
# the report generator's and the key pages' print rules stay on those pages,
# and that the site's grey active tab is the same on every tab bar.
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

    it "leaves the footer out of a printed key request" do
      key_request = create(:key_request, :status_approved, :all_questions_answered,
                           user: admin, supervisor: admin, space: create(:space))
      log_in_as(admin, to: key_request_path(key_request))
      expect(page).to have_css("footer")
      expect(footer_display_in_print).to eq("none")
    end
  end

  describe "the active tab" do
    # The sunken surface with body text: light grey on the light theme, dark grey on the dark theme.
    let(:tab_colours) do
      {
        "light" => { background: "rgb(233, 236, 239)", text: "rgb(33, 37, 41)" },
        "dark" => { background: "rgb(52, 58, 64)", text: "rgb(222, 226, 230)" }
      }
    end

    def visit_in_theme(path, theme)
      page.driver.browser.manage.add_cookie(name: "theme", value: theme, path: "/")
      visit path
    end

    it "is grey with body text on the report generator's reports, in either theme" do
      create(:space, name: "Makerspace")
      path = admin_report_generator_index_path(report_type: "frequent_visitors")
      log_in_as(admin, to: path)
      tab_colours.each do |theme, colours|
        visit_in_theme(path, theme)
        expect(page).to have_css("html[data-bs-theme='#{theme}'] #frequent_visitors_tabs .nav-link.active")
        expect(style_of("#frequent_visitors_tabs .nav-link.active", "backgroundColor")).to eq(colours[:background])
        expect(style_of("#frequent_visitors_tabs .nav-link.active", "color")).to eq(colours[:text])
      end
    end

    it "is grey with body text on a tab bar on another page, in either theme" do
      log_in_as(admin, to: user_path(admin.username))
      tab_colours.each do |theme, colours|
        visit_in_theme(user_path(admin.username), theme)
        expect(page).to have_css("html[data-bs-theme='#{theme}'] #home-tab.active")
        expect(style_of("#home-tab", "backgroundColor")).to eq(colours[:background])
        expect(style_of("#home-tab", "color")).to eq(colours[:text])
      end
    end
  end
end
