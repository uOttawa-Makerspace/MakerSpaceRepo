# frozen_string_literal: true

require "rails_helper"

# The help layouts (licences and getting started) render <main class="help-grid">.
# Its 12-column grid, width limit and white card come from licenses.scss.
RSpec.describe "Help pages grid layout", type: :system, skip_bullet: true do
  def style_of(selector, property)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json}))[#{property.to_json}]")
  end

  def rect_of(selector)
    page.evaluate_script(<<~JS)
      (function () {
        var r = document.querySelector(#{selector.to_json}).getBoundingClientRect();
        return { left: r.left, right: r.right };
      })()
    JS
  end

  it "lays the licence page out as a limited-width grid with a side panel" do
    visit licenses_cca_path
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
    expect(page).to have_css("main.help-grid section#help dd img")
    content = rect_of("main.help-grid > section#help")
    limit = content["right"] + 1
    script = "Array.from(document.querySelectorAll('section#help img'))" \
             ".every(function(i){return i.getBoundingClientRect().right <= #{limit}})"
    expect(page.evaluate_script(script)).to be(true)
    expect(rect_of(".help-side-panel")["left"]).to be >= content["right"]
  end

  it "shows the contact note below the grid columns on getting started pages" do
    visit getting_started_cr_path
    expect(page).to have_css("main.help-grid > div.contact")
    expect(style_of("main.help-grid > div.contact", "fontSize")).to eq("11.2px")
  end
end
