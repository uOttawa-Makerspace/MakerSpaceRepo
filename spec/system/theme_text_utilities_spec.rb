# frozen_string_literal: true

require "rails_helper"

# Bootstrap's text, background and border utilities take the app's theme
# colours from CSS variables (utility-variables() in tokens/_utilities.scss), not
# from !important overrides. Pinned as computed colours of sample markup on the
# login page, in both themes.
RSpec.describe "Theme colours of Bootstrap utilities", type: :system, skip_bullet: true do
  def sample
    <<~HTML
      <div id="utility-sample">
        <span id="muted" class="text-muted">a</span>
        <span id="dark" class="text-dark">a</span>
        <span id="secondary" class="text-secondary">a</span>
        <span id="primary" class="text-primary">a</span>
        <span id="success" class="text-success">a</span>
        <span id="danger" class="text-danger">a</span>
        <span id="tint" class="badge bg-success-subtle text-success">a
          <span id="nested" class="text-success">b</span>
        </span>
        <div id="light" class="bg-light">a</div>
        <div id="white" class="bg-white">a</div>
        <div id="border" class="border border-primary">a</div>
      </div>
    HTML
  end

  def show_sample(theme)
    visit login_path
    page.execute_script(<<~JS, theme, sample)
      document.documentElement.setAttribute("data-bs-theme", arguments[0]);
      document.body.insertAdjacentHTML("beforeend", arguments[1]);
    JS
    expect(page).to have_css("html[data-bs-theme='#{theme}']")
    expect(page).to have_css("#utility-sample")
  end

  def style_of(id, property)
    page.evaluate_script("getComputedStyle(document.getElementById(#{id.to_json}))[#{property.to_json}]")
  end

  it "uses Bootstrap's colours and the app's text orange, red and green on the light theme" do
    show_sample("light")
    expect(style_of("muted", "color")).to eq("rgba(33, 37, 41, 0.75)")
    expect(style_of("dark", "color")).to eq("rgb(33, 37, 41)")
    expect(style_of("secondary", "color")).to eq("rgb(112, 112, 112)")
    expect(style_of("primary", "color")).to eq("rgb(196, 60, 31)")
    expect(style_of("success", "color")).to eq("rgb(20, 108, 67)")
    expect(style_of("danger", "color")).to eq("rgb(175, 0, 0)")
    expect(style_of("light", "backgroundColor")).to eq("rgb(248, 249, 250)")
    expect(style_of("white", "backgroundColor")).to eq("rgb(255, 255, 255)")
    expect(style_of("border", "borderTopColor")).to eq("rgb(226, 72, 41)")
  end

  it "uses the lighter text shades and the raised surface on the dark theme" do
    show_sample("dark")
    expect(style_of("muted", "color")).to eq("rgb(173, 181, 189)")
    expect(style_of("dark", "color")).to eq("rgb(222, 226, 230)")
    expect(style_of("secondary", "color")).to eq("rgb(160, 160, 160)")
    expect(style_of("primary", "color")).to eq("rgb(255, 107, 74)")
    expect(style_of("success", "color")).to eq("rgb(117, 183, 152)")
    expect(style_of("danger", "color")).to eq("rgb(234, 134, 143)")
    expect(style_of("light", "backgroundColor")).to eq("rgb(43, 48, 53)")
    expect(style_of("white", "backgroundColor")).to eq("rgb(43, 48, 53)")
    expect(style_of("border", "borderTopColor")).to eq("rgb(255, 107, 74)")
  end

  # The tint's colour variable is not inherited, so success text inside the
  # tinted element keeps its own colour.
  it "darkens success text on a pale green tint, and only that element" do
    show_sample("light")
    expect(style_of("tint", "color")).to eq("rgb(10, 54, 34)")
    expect(style_of("nested", "color")).to eq("rgb(20, 108, 67)")
  end
end
