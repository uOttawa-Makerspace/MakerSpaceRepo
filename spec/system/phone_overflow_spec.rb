# frozen_string_literal: true

require "rails_helper"

# On a 390px phone no visible element of a public page may cross the screen
# edge. The page itself hides horizontal scrolling (html and body), so the
# check measures the elements, not the scroll width. A part that scrolls on
# purpose (carousel, responsive table) is skipped; a part that is merely
# clipped (the footer) is not.
RSpec.describe "Public pages on a phone", type: :system, skip_bullet: true do
  phone_width = 390
  pages = %w[
    / /about /contact /calendar /hours /get_involved /resources /labs /explore /faq /help
    /terms_of_service /changelog /login /new /forgot_password /development_programs
    /licenses/common_creative_attribution /getting-started/setting-up-account /job_orders/landing
    /badges /learning_area /videos
  ]

  crossing_elements = <<~JS
    (function () {
      var width = document.documentElement.clientWidth;
      var scrolls = /(auto|scroll)/;
      return Array.from(document.body.querySelectorAll("*")).filter(function (el) {
        var r = el.getBoundingClientRect();
        if (r.width === 0 || r.height === 0 || (r.right <= width + 1 && r.left >= -1)) return false;
        for (var a = el; a && a !== document.body; a = a.parentElement) {
          var s = getComputedStyle(a);
          if (s.position === "fixed" || s.visibility === "hidden" || (a !== el && scrolls.test(s.overflowX))) return false;
        }
        return true;
      }).map(function (el) { return el.tagName.toLowerCase() + "#" + el.id + "." + el.className; });
    })()
  JS

  before do
    stub_request(:post, %r{\Ahttps://[^/]+\.myshopify\.com/admin/api/}).to_return(
      status: 200,
      body: { data: { collections: { nodes: [{ "id" => "1", "handle" => "filament", "title" => "Filament",
                                              "description" => "", "image" => nil }] } } }.to_json
    )
    stub_request(:get, %r{\Ahttps://simpli\.events/api/organizer/}).to_return(status: 200, body: { events: [] }.to_json)
    page.driver.browser.manage.window.resize_to(phone_width, 844)
  end

  pages.each do |path|
    it "keeps #{path} inside the screen" do
      visit path
      expect(page).to have_css("footer")
      expect(page.evaluate_script("document.documentElement.clientWidth")).to be <= phone_width
      expect(page.evaluate_script(crossing_elements)).to eq([])
    end
  end

  it "fits a Makerstore card inside the carousel slot" do
    visit "/"
    expect(page).to have_css("#storeCarousel .card")
    script = "var c = document.getElementById('storeCarousel');" \
             "return c.querySelector('.card').getBoundingClientRect().width <= c.clientWidth + 1"
    expect(page.evaluate_script("(function(){#{script}})()")).to be(true)
  end
end
