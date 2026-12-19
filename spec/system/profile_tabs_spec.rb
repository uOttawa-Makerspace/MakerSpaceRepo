# frozen_string_literal: true

require "rails_helper"

# Opening a profile tab puts it in the address (so a reload or a form sent from
# it comes back to it) without moving the page: a click made just after a tab
# opens must land on the control that was under the pointer.
RSpec.describe "Profile tabs", type: :system do
  let!(:admin) { create(:user, :admin) }
  let!(:member) { create(:user, :staff) }

  def address_and_scroll
    page.evaluate_script("[location.hash, window.scrollY]")
  end

  before do
    log_in_as(admin)
    visit user_path(member.username)
    # The page scrolls smoothly; an instant scroll would show at once, so the
    # checks below need no waiting to see a scroll that happened.
    page.execute_script("document.documentElement.style.scrollBehavior = 'auto'")
  end

  it "puts an opened tab and sub tab in the address and keeps the page where it is" do
    find("#admin-tab").click
    expect(page).to have_css("#admin-roles", visible: true)
    expect(address_and_scroll).to eq(["#adminTabPane", 0])

    find("#admin-rename-pill").click
    expect(page).to have_css("#admin-rename", visible: true)
    expect(address_and_scroll).to eq(["#admin-rename", 0])
  end

  it "reopens the tab named by the address on a reload" do
    find("#admin-tab").click
    find("#admin-rename-pill").click
    expect(page).to have_css("#admin-rename", visible: true)
    expect(address_and_scroll.first).to eq("#admin-rename")

    refresh
    expect(page).to have_css("#admin-rename", visible: true)
  end
end
