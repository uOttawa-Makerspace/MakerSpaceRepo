# frozen_string_literal: true

require "rails_helper"

# On a phone (390px) every header bar shows its brand and its menu toggler on one line. The main
# header puts the toggler at the end of the bar; the area headers below it (MakerRoom, Staff Area,
# Admin Area, Volunteer, Development Program) put theirs in the same place. The toggler opens the
# bar's menu.
RSpec.describe "Header menu toggler on a phone", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }

  before do
    stub_request(:get, %r{\Ahttps://simpli\.events/api/organizer/}).to_return(status: 200, body: { events: [] }.to_json)
  end

  def open_at_phone_width(path)
    page.driver.browser.manage.window.resize_to(390, 900)
    log_in_as(admin, to: path)
  end

  # Where the toggler of the bar whose menu is #menu_id sits, from the elements' own bounding boxes:
  # "end" when its right edge meets the bar's content edge, "after_brand" when it follows the brand
  # directly. Also whether it shares a line with the brand.
  def toggler_placement(menu_id)
    page.evaluate_script(<<~JS, menu_id)
      (function (menuId) {
        var nav = document.getElementById(menuId).closest("nav");
        var bar = nav.querySelector(".container-fluid");
        var brand = nav.querySelector(".navbar-brand");
        var toggler = nav.querySelector(".navbar-toggler");
        var barBox = bar.getBoundingClientRect();
        var brandBox = brand.getBoundingClientRect();
        var togglerBox = toggler.getBoundingClientRect();
        var contentEnd = barBox.right - parseFloat(getComputedStyle(bar).paddingRight);
        var afterBrand = brandBox.right + parseFloat(getComputedStyle(brand).marginRight);
        var side = Math.abs(contentEnd - togglerBox.right) < 1 ? "end"
          : (Math.abs(togglerBox.left - afterBrand) < 1 ? "after_brand" : "elsewhere");
        return { side: side, oneLine: togglerBox.top < brandBox.bottom && brandBox.top < togglerBox.bottom };
      })(arguments[0])
    JS
  end

  def expect_toggler_opening(menu_id, link_text)
    expect(page).to have_css("##{menu_id}", visible: :all)
    expect(toggler_placement(menu_id)).to eq("side" => "end", "oneLine" => true)
    open_menu(menu_id)
    expect(page).to have_css("##{menu_id} .nav-link", text: /#{Regexp.escape(link_text)}/i, visible: :visible)
  end

  def open_menu(menu_id)
    page.find("##{menu_id}", visible: :all).ancestor("nav").find(".navbar-toggler").click
    expect(page).to have_css("##{menu_id}.show")
  end

  it "puts the main header's toggler at the end of the bar, and it opens the menu" do
    open_at_phone_width(root_path)
    expect_toggler_opening("navbarSupportedContent", "Home")
  end

  it "puts the MakerRoom header's toggler at the end of the bar, and it opens the menu" do
    create(:sub_space, name: "Quiet Room")
    open_at_phone_width(sub_space_booking_index_path)
    expect_toggler_opening("navbarSubSpaceBooking", "Quiet Room")
  end

  it "puts the Staff Area header's toggler at the end of the bar, and it opens the menu" do
    open_at_phone_width(staff_training_sessions_path)
    expect_toggler_opening("staffNavbarContent", "New Training Session")
  end

  it "puts the Admin Area header's toggler at the end of the bar, and it opens the menu" do
    open_at_phone_width(admin_announcements_path)
    expect_toggler_opening("adminNavbarContent", I18n.t("admin.lockers"))
  end

  it "puts the Volunteer header's toggler at the end of the bar, and it opens the menu" do
    open_at_phone_width(volunteer_tasks_path)
    expect_toggler_opening("volunteerNavbarContent", I18n.t("volunteers.navbar.my_stats"))
  end

  it "shows the Volunteer bar without a toggler to someone outside the program, who has no menu to open" do
    page.driver.browser.manage.window.resize_to(390, 900)
    log_in_as(create(:user, :regular_user), to: volunteers_path)
    bar = page.find("nav", text: "Volunteer Program")
    expect(bar).to have_css(".navbar-brand")
    expect(bar).to have_no_css(".navbar-toggler", visible: :all)
  end

  it "puts the Development Program header's toggler at the end of the bar, and it opens the menu" do
    open_at_phone_width(development_programs_path)
    expect_toggler_opening("devprog-nav", I18n.t("layouts.development_program_header.learning_area"))
  end

  # The menu opened at the path, then another page loaded with the first link of it.
  def leave_by_the_menu(path, menu_id)
    open_at_phone_width(path)
    wait_for_app_js
    open_menu(menu_id)
    first("##{menu_id} a.nav-link:not(.dropdown-toggle)[href^='/']:not([href='#{path}'])").click
    expect(page).to have_no_current_path(path)
  end

  def expect_menu_closed_on_return(path, menu_id)
    leave_by_the_menu(path, menu_id)
    visit path
    wait_for_app_js

    expect(page).to have_css("##{menu_id}", visible: :all)
    expect(page).to have_no_css("##{menu_id}", visible: :visible)
  end

  it "starts the main menu closed again after a link in it was followed" do
    expect_menu_closed_on_return(explore_path, "navbarSupportedContent")
  end

  it "starts an area menu closed again after a link in it was followed" do
    expect_menu_closed_on_return(staff_training_sessions_path, "staffNavbarContent")
  end

  it "starts the Job Orders menu closed again after a link in it was followed" do
    expect_menu_closed_on_return(landing_job_orders_path, "navbarJobOrders")
  end
end
