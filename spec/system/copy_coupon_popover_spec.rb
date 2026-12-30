# frozen_string_literal: true

require "rails_helper"

# The Copy button of a coupon says "copied" in one popover.
RSpec.describe "Copying a coupon code", type: :system, skip_bullet: true do
  it "opens one popover" do
    user = create(:user)
    create(:coupon_code, :claimed, user: user, code: "MINE-123", dollar_cost: 5)
    log_in_as(user, to: discount_codes_path)
    wait_for_app_js

    find(".clipboard-btn", text: "Copy").click
    expect(page).to have_css(".popover")
    expect(page).to have_css(".popover", count: 1)
  end
end
