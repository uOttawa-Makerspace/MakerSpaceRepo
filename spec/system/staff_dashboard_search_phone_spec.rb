# frozen_string_literal: true

require "rails_helper"

# The staff dashboard's search results on a phone, where the table is wider than the screen.
RSpec.describe "The staff search results on a phone", type: :system do
  let(:space) { create(:space, name: "JMTS") }
  let(:staff) { create(:user, :staff, space: space) }
  let!(:visitor) do
    create(:user, :regular_user, name: "Gone Person", email: "another.rather.long.address@example.test")
  end

  # Brings the element on screen only as a finger can: the page down, then each box that scrolls sideways to its
  # end (the page itself does not scroll sideways). Says whether a tap on the element's centre would then hit it.
  def reachable?(element)
    page.evaluate_script(<<~JS, element)
      (function (target) {
        window.scrollBy({ top: target.getBoundingClientRect().top - window.innerHeight / 2, behavior: "instant" });
        for (let box = target.parentElement; box; box = box.parentElement) {
          if (["auto", "scroll"].includes(getComputedStyle(box).overflowX)) box.scrollLeft = box.scrollWidth;
        }
        const at = target.getBoundingClientRect();
        return target.contains(document.elementFromPoint(at.x + at.width / 2, at.y + at.height / 2));
      })(arguments[0])
    JS
  end

  it "lets a search result be signed in" do
    on_phone do
      log_in_as(staff, to: staff_dashboard_search_path(query: "Gone Person"))
      wait_for_app_js
      expect(page).to have_css("#table-js-search_wrapper")
      button = find("#table-js-search button.check-button")
      expect(reachable?(button)).to be(true)
      button.click

      expect(page).to have_current_path(staff_dashboard_index_path(space_id: space.id))
      expect(LabSession.active.where(space: space, user: visitor)).to be_exists
    end
  end
end
