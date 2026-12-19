# frozen_string_literal: true

require "rails_helper"

# The dark theme mutes the table library's controls around a table (page
# length, search, row count) and draws the header's bottom border in the
# theme's border colour. Pinned as computed styles on the admin job order list.
RSpec.describe "Dark theme table controls", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }

  def style_of(selector, property)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json}))[#{property.to_json}]")
  end

  before do
    seed_job_statuses!
    make_job_order!(owner: create(:user, :regular_user), status_key: :staff_approval)
    visit "/robots.txt"
    page.driver.browser.manage.add_cookie(name: "theme", value: "dark", path: "/")
    log_in_as(admin, to: admin_job_orders_path)
    expect(page).to have_css("html[data-bs-theme='dark'] .dt-container .dt-info")
  end

  it "shows the page length, search and row count labels in the muted text colour" do
    muted = "rgba(222, 226, 230, 0.75)" # --bs-secondary-color in the dark theme
    expect(style_of(".dt-length label", "color")).to eq(muted)
    expect(style_of(".dt-search label", "color")).to eq(muted)
    expect(style_of(".dt-info", "color")).to eq(muted)
  end

  it "draws the header's bottom border in the theme border colour" do
    expect(style_of("table.dataTable thead th", "borderBottomColor")).to eq("rgb(73, 80, 87)")
  end
end
