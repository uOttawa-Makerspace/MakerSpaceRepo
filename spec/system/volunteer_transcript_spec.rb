# frozen_string_literal: true

require "rails_helper"

# The volunteer transcript is a standalone printable page. Its stylesheet
# (Bootstrap themed with the CEED orange, and Font Awesome) comes from the app's own build,
# so the page loads nothing from another host.
RSpec.describe "Volunteer transcript page", type: :system, skip_bullet: true do
  include BrowserAuthHelper

  def style_of(selector, property, pseudo = nil)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json}), #{pseudo.to_json})[#{property.to_json}]")
  end

  it "styles the page from the app's own assets, with no request to another host" do
    user = create(:user, :volunteer_with_volunteer_program)
    log_in_as(user)
    visit transcript_volunteers_path
    expect(page).to have_text("Official Volunteer Service Record")

    # The CEED orange (the text orange of the shared variables) themes the buttons, the title
    # and the header rule; the CEED logo heads the page.
    expect(style_of(".btn-primary", "backgroundColor")).to eq("rgb(196, 60, 31)")
    expect(style_of(".institution-name", "color")).to eq("rgb(196, 60, 31)")
    expect(style_of(".brand-border", "borderBottomColor")).to eq("rgb(196, 60, 31)")
    expect(page).to have_css("img[alt='CEED logo']")
    expect(page.evaluate_script("document.querySelector(\"img[alt='CEED logo']\").naturalWidth")).to be > 0
    expect(style_of(".transcript-card", "maxWidth")).to eq("900px")
    expect(style_of(".fa-print", "fontFamily", "::before")).to include("Font Awesome")

    origin = page.evaluate_script("location.origin")
    resources = page.evaluate_script("performance.getEntriesByType('resource').map(e => e.name)")
    expect(resources).to include(a_string_matching(/\.css\z/))
    expect(resources).to all(start_with("#{origin}/"))
  end

  it "opens the print dialog and closes the window from its buttons" do
    user = create(:user, :volunteer_with_volunteer_program)
    log_in_as(user)
    visit transcript_volunteers_path
    expect(page).to have_css("html[data-app-js-ready='true']", visible: :all)
    page.execute_script(<<~JS)
      window.print = () => { document.body.dataset.printed = "true"; };
      window.close = () => { document.body.dataset.closed = "true"; };
    JS

    click_button "Print or Save as PDF"
    expect(page).to have_css("body[data-printed='true']")
    expect(page).to have_no_css("body[data-closed]")

    click_button "Close Window"
    expect(page).to have_css("body[data-closed='true']")
  end
end
