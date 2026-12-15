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

  def desktop_link_layout
    page.evaluate_script(<<~JS)
      (function () {
        var groups = document.querySelectorAll("footer .link-separator");
        var first = groups[0].getBoundingClientRect();
        var second = groups[1].getBoundingClientRect();
        var links = groups[0].closest(".col").getBoundingClientRect();
        var newsletter = document.querySelector("footer a.btn").closest(".col").getBoundingClientRect();
        return {
          groups_share_a_line: Math.abs(first.top - second.top) < 1,
          second_group_right_of_first: second.left >= first.right,
          links_below_newsletter: links.top >= newsletter.bottom
        };
      })()
    JS
  end

  it "puts the links on their own line with both groups side by side at 1280px" do
    open_footer(1280, "en")
    expect(desktop_link_layout).to eq(
      "groups_share_a_line" => true, "second_group_right_of_first" => true, "links_below_newsletter" => true
    )
  end

  [[390, "en"], [390, "fr"], [576, "en"], [576, "fr"]].each do |width, locale|
    it "keeps every footer link inside the footer at #{width}px in #{locale}" do
      open_footer(width, locale)
      expect(links_outside_footer_content).to eq([])
    end
  end
end
