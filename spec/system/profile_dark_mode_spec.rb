# frozen_string_literal: true

require "rails_helper"

# A profile's sidebar, balance and membership button in the dark theme.
RSpec.describe "Profile in the dark theme", type: :system do
  let(:owner) { create(:user, :regular_user) }

  before do
    log_in_as(owner)
    page.driver.browser.manage.add_cookie(name: "theme", value: "dark", path: "/")
    visit user_path(owner.username)
    expect(page).to have_css("html[data-bs-theme='dark'] .profile-work")
    wait_for_page_settled
  end

  def style(selector, property)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json})).#{property}")
  end

  it "has readable sidebar headings" do
    violations = AxeAudit.run(page, only: %w[color-contrast]).flat_map { |v| v.nodes.map { |n| n.target.join(" ") } }

    expect(violations).to eq([])
  end

  it "shows the coin in a light colour" do
    expect(style(".profile-head img.ccs", "filter")).to include("invert(1)")
  end

  it "draws the membership button dark" do
    red, green, blue = style(".profile-head a.rounded-pill", "backgroundColor").scan(/\d+/).map(&:to_i)

    expect([red, green, blue].max).to be < 100
  end
end
