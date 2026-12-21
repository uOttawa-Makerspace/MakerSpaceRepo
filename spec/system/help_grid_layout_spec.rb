# frozen_string_literal: true

require "rails_helper"

# The help layouts (licences and getting started) render <main class="help-grid">.
# Its 12-column grid, width limit and card colours come from licenses.scss.
RSpec.describe "Help pages grid layout", type: :system, skip_bullet: true do
  def style_of(selector, property)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json}))[#{property.to_json}]")
  end

  # With no theme cookie the page starts dark (shared/_theme_init), so colour pins set the theme.
  def visit_in_theme(path, theme)
    visit "/robots.txt"
    page.driver.browser.manage.add_cookie(name: "theme", value: theme, path: "/")
    visit path
    expect(page).to have_css("html[data-bs-theme='#{theme}']")
  end

  def rect_of(selector)
    page.evaluate_script(<<~JS)
      (function () {
        var r = document.querySelector(#{selector.to_json}).getBoundingClientRect();
        return { left: r.left, right: r.right, width: r.width, top: r.top, bottom: r.bottom, height: r.height };
      })()
    JS
  end

  it "lays the licence page out as a limited-width grid with a side panel" do
    visit_in_theme(licenses_cca_path, "light")
    expect(page).to have_css("main.help-grid .help-side-panel")
    expect(style_of("main.help-grid", "display")).to eq("grid")
    expect(style_of("main.help-grid", "maxWidth")).to eq("1120px")
    expect(style_of("main.help-grid", "backgroundColor")).to eq("rgb(255, 255, 255)")
    content = rect_of("main.help-grid > section#help")
    panel = rect_of(".help-side-panel")
    expect(content["right"]).to be <= panel["left"]
  end

  it "keeps getting started screenshots inside the content column" do
    visit getting_started_sua_path
    expect(page).to have_css("main.help-grid section#help ol.steps li img")
    content = rect_of("main.help-grid > section#help")
    limit = content["right"] + 1
    script = "Array.from(document.querySelectorAll('section#help img'))" \
             ".every(function(i){return i.getBoundingClientRect().right <= #{limit}})"
    expect(page.evaluate_script(script)).to be(true)
    expect(rect_of(".help-side-panel")["left"]).to be >= content["right"]
  end

  it "spans the full grid width with readable text on getting started pages" do
    visit_in_theme(getting_started_cr_path, "light")
    expect(page).to have_css("main.help-grid > div.contact")
    expect(rect_of("main.help-grid > div.contact")["width"]).to be >= rect_of("main.help-grid > section#help")["width"]
    expect(style_of("main.help-grid > div.contact", "color")).to eq("rgb(112, 112, 112)")
  end

  it "shows headings in the body text colour and underlined orange links" do
    visit_in_theme(licenses_cca_path, "light")
    expect(page).to have_css("section#help a")
    expect(style_of("section#help div.title", "color")).to eq("rgb(33, 37, 41)")
    expect(style_of("section#help div.title", "borderBottomColor")).to eq("rgb(196, 60, 31)")
    expect(style_of("section#help div.sub-title", "color")).to eq("rgb(33, 37, 41)")
    expect(style_of("section#help", "color")).to eq("rgb(33, 37, 41)")
    expect(style_of("section#help a", "color")).to eq("rgb(196, 60, 31)")
    expect(style_of("section#help a", "textDecorationLine")).to eq("underline")
  end

  it "follows the dark theme on the help card, with readable text and links" do
    visit_in_theme(getting_started_cr_path, "dark")
    expect(style_of("main.help-grid > div.contact", "color")).to eq("rgb(160, 160, 160)")
    expect(style_of("main.help-grid > div.contact a", "color")).to eq("rgb(255, 107, 74)")
    expect(style_of("main.help-grid > div.contact a", "textDecorationLine")).to eq("underline")
    expect(style_of("main.help-grid", "backgroundColor")).to eq("rgb(33, 37, 41)")
    expect(style_of("section#help div.title", "color")).to eq("rgb(222, 226, 230)")
    expect(style_of("section#help", "color")).to eq("rgb(222, 226, 230)")
    expect(rect_of("main.help-grid > div.contact")["bottom"]).to be <= rect_of("main.help-grid")["bottom"]
  end

  describe "side list of help pages" do
    def at_width(width)
      page.driver.browser.manage.window.resize_to(width, 900)
    end

    def font_px(selector) = style_of(selector, "fontSize").to_f

    it "offers the other getting started pages on a phone, with tappable links" do
      at_width(390)
      visit getting_started_sua_path
      expect(page).to have_link(href: getting_started_cr_path)
      expect(page).to have_link(href: getting_started_sua_path)
      expect(rect_of(".help-side-panel a[href='#{getting_started_cr_path}']")["height"]).to be >= 44
    end

    it "offers every licence page on a phone" do
      at_width(390)
      visit licenses_ancnd_path
      %i[cca ccasa ccand ccanc ancsa ancnd].each do |key|
        expect(page).to have_link(href: send("licenses_#{key}_path"))
      end
    end

    it "insets the text from the screen edge on a phone" do
      at_width(390)
      visit licenses_cca_path
      expect(page).to have_css("main.help-grid > section#help")
      content = rect_of("main.help-grid > section#help .title")
      viewport = page.evaluate_script("document.documentElement.clientWidth")
      expect(content["left"]).to be >= 12
      expect(content["right"]).to be <= viewport - 12
    end

    it "marks the current page in the list" do
      visit getting_started_cr_path
      expect(page).to have_css(".help-side-panel a[aria-current='page'][href='#{getting_started_cr_path}']")
      expect(page).to have_css(".help-side-panel a[aria-current]", count: 1)
      current = ".help-side-panel a[aria-current='page']"
      other = ".help-side-panel a[href='#{getting_started_sua_path}']"
      expect(style_of(current, "fontWeight")).not_to eq(style_of(other, "fontWeight"))
    end

    it "underlines a side list link only while it is hovered" do
      visit getting_started_cr_path
      link = ".help-side-panel a[href='#{getting_started_sua_path}']"
      expect(style_of(link, "textDecorationLine")).to eq("none")
      find(link).hover
      expect(page).to have_css("#{link}:hover")
      expect(style_of(link, "textDecorationLine")).to eq("underline")
    end

    it "keeps the side panel on the right of the content on a 1280px desktop, with readable links and note" do
      at_width(1280)
      visit getting_started_sua_path
      expect(page).to have_css(".help-side-panel a[href='#{getting_started_cr_path}']")
      content = rect_of("main.help-grid > section#help")
      panel = rect_of(".help-side-panel")
      expect(panel["left"]).to be >= content["right"]
      expect(panel["top"]).to be < content["bottom"]
      expect(font_px(".help-side-panel a[href='#{getting_started_cr_path}']")).to be >= 16
      expect(font_px("main.help-grid > div.contact")).to be_between(14, font_px("main.help-grid > section#help"))
    end
  end
end
