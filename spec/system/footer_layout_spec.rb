# frozen_string_literal: true

require "rails_helper"

# The footer's link columns must stay inside the footer's padding box (the edge
# where its overflow is clipped) and inside the viewport. Because the footer
# clips its overflow, an overflowing link is hidden rather than causing a
# horizontal scroll bar. Links are blocks as wide as their column, so the text
# itself is measured with a range.
RSpec.describe "Footer layout", type: :system, skip_bullet: true do
  def open_footer(width, locale)
    page.driver.browser.manage.window.resize_to(width, 900)
    visit "#{contact_path}?locale=#{locale}"
    expect(page).to have_css("footer .link-separator a", minimum: 6)
  end

  def links_outside_footer_content
    page.evaluate_script(<<~JS)
      (function () {
        var footer = document.querySelector("footer");
        var box = footer.getBoundingClientRect();
        var left = Math.max(0, box.left);
        var right = Math.min(document.documentElement.clientWidth, box.right);
        return Array.from(footer.querySelectorAll("a")).filter(function (a) {
          var range = document.createRange();
          range.selectNodeContents(a);
          var r = range.getBoundingClientRect();
          return r.left < left - 0.5 || r.right > right + 0.5;
        }).map(function (a) { return a.textContent.trim(); });
      })()
    JS
  end

  [[390, "en"], [390, "fr"], [576, "en"], [576, "fr"]].each do |width, locale|
    it "keeps every footer link inside the footer at #{width}px in #{locale}" do
      open_footer(width, locale)
      expect(links_outside_footer_content).to eq([])
    end
  end
end
