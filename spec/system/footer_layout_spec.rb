# frozen_string_literal: true

require "rails_helper"

# On a phone the footer's link columns must wrap inside the page instead of
# running past both screen edges.
RSpec.describe "Footer layout", type: :system, skip_bullet: true do
  def open_footer_at(width)
    page.driver.browser.manage.window.resize_to(width, 900)
    visit contact_path
    expect(page).to have_css("footer .link-separator a", minimum: 6)
  end

  it "keeps every footer link inside the viewport on a 390px phone, with no horizontal scroll" do
    open_footer_at(390)
    outside = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("footer a")).filter(function (a) {
        var r = a.getBoundingClientRect();
        return r.left < 0 || r.right > document.documentElement.clientWidth;
      }).map(function (a) { return a.textContent.trim(); })
    JS
    expect(outside).to eq([])
    expect(page.evaluate_script("document.documentElement.scrollWidth <= document.documentElement.clientWidth")).to be(true)
  end
end
