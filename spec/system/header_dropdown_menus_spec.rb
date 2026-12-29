# frozen_string_literal: true

require "rails_helper"

# Every menu of the header bars, from 1200px where the bar is expanded. An open menu lines up with
# the side of its button it opens from, stays inside the window however long the names are, and has
# the same space below its last item as above its first. Nothing is drawn over the menu's edge
# to point at the button.
RSpec.describe "Header dropdown menus", type: :system, skip_bullet: true do
  let(:space) { create(:space, name: "Lab") }

  before do
    stub_request(:get, %r{\Ahttps://simpli\.events/api/organizer/}).to_return(status: 200, body: { events: [] }.to_json)
    # A short button over a very wide menu
    create(:sub_space, name: "Electronics and textile room with a very long name indeed", space:)
    create(:sub_space, name: "Quiet room", space:)
  end

  def member_in_development_program
    create(:user, :regular_user).tap { |user| Program.create!(user:, program_type: Program::DEV_PROGRAM) }
  end

  # How many menus each page's bars have for this person: "main" is the bar at the top, any other
  # page is counted by its area bar.
  def pages_of(role)
    pages = { "main" => [root_path, role == :guest ? 3 : 4] }
    pages["rooms"] = [sub_space_booking_index_path, 1] unless role == :guest
    pages.merge(area_pages_of(role))
  end

  def area_pages_of(role)
    staff_pages = { "staff" => [staff_dashboard_index_path, 1], "volunteer" => [volunteer_tasks_path, 4] }
    {
      guest: {},
      member: { "development" => [proficient_projects_path, 1] },
      volunteer: { "volunteer" => [volunteer_tasks_path, 1] },
      staff: staff_pages.merge("development" => [proficient_projects_path, 3]),
      admin: staff_pages.merge("admin" => [admin_announcements_path, 5], "development" => [proficient_projects_path, 6])
    }.fetch(role)
  end

  def user_of(role)
    case role
    when :member then member_in_development_program
    when :volunteer then create(:user, :volunteer_with_volunteer_program)
    when :staff then create(:user, :staff, space:, username: "Kim")
    when :admin then create(:user, :admin, space:, username: "W" * 19)
    end
  end

  def toggles_of(bar)
    selector = bar == "main" ? "nav.navbar:not(.navbar-staff)" : "nav.navbar-staff"
    all("#site-header #{selector} .dropdown > [data-bs-toggle='dropdown']")
  end

  # Where the open menu stands against its button and the window, and the spaces inside it.
  def measure(toggle)
    page.evaluate_script(<<~JS, toggle)
      (function (toggle) {
        var menu = toggle.parentElement.querySelector(".dropdown-menu");
        var style = getComputedStyle(menu);
        var box = menu.getBoundingClientRect();
        var button = toggle.getBoundingClientRect();
        var side = menu.classList.contains("dropdown-menu-end") ? "right" : "left";
        var children = Array.from(menu.children).filter(function (child) { return child.getClientRects().length; });
        var first = children[0].getBoundingClientRect(), last = children[children.length - 1].getBoundingClientRect();
        var above = first.top - box.top - parseFloat(style.borderTopWidth);
        var below = box.bottom - last.bottom - parseFloat(style.borderBottomWidth);
        return { name: toggle.innerText.trim(), side: side, menuSide: box[side], buttonSide: button[side],
                 inside: box.left >= 0 && box.right <= document.documentElement.clientWidth,
                 above: Math.round(above), below: Math.round(below),
                 pointer: getComputedStyle(menu, "::before").content };
      })(arguments[0])
    JS
  end

  def faults_of(menu)
    faults = [side_fault(menu), window_fault(menu), spacing_fault(menu), pointer_fault(menu)].compact
    faults.map { |fault| "#{menu['name']}: #{fault}" }
  end

  def side_fault(menu)
    side, of_menu, of_button = menu.values_at("side", "menuSide", "buttonSide")
    "#{side} edge at #{of_menu}, its button's at #{of_button}" if (of_menu - of_button).abs > 1
  end

  def window_fault(menu)
    "reaches outside the window" unless menu["inside"]
  end

  def spacing_fault(menu)
    above, below = menu.values_at("above", "below")
    "#{above}px above, #{below}px below" unless above == below
  end

  def pointer_fault(menu)
    "a pointer is drawn (#{menu['pointer']})" unless menu["pointer"] == "none"
  end

  def open_and_measure(toggle)
    toggle.click
    expect(page).to have_css("#site-header .dropdown-menu.show", count: 1)
    measure(toggle).tap do
      toggle.click
      expect(page).to have_no_css("#site-header .dropdown-menu.show")
    end
  end

  def faults_on(bar, path, count, locale)
    visit "#{path}?locale=#{locale}"
    wait_for_app_js
    toggles = toggles_of(bar)
    expect(toggles.size).to eq(count), "#{bar}: #{toggles.size} menus, expected #{count}"
    toggles.flat_map { |toggle| faults_of(open_and_measure(toggle)) }
  end

  it "opens the MakerRoom space menu from the keyboard" do
    log_in_as(create(:user, :regular_user), to: sub_space_booking_index_path)
    wait_for_app_js

    find("#site-header nav.navbar-staff .navbar-brand").send_keys(:tab)
    expect(page).to have_css("nav.navbar-staff [data-bs-toggle='dropdown']:focus", text: /Lab/i)
    find("nav.navbar-staff [data-bs-toggle='dropdown']:focus").send_keys(:enter)

    expect(page).to have_css("nav.navbar-staff .dropdown-menu.show a", text: "Quiet room")
  end

  %i[guest member volunteer staff admin].each do |role|
    [1280, 1920].each do |width|
      %w[en fr].each do |locale|
        it "opens every menu of a #{role} at its button, evenly spaced, at #{width}px in #{locale}" do
          user = user_of(role)
          log_in_as(user) if user
          page.driver.browser.manage.window.resize_to(width, 1000)

          faults = pages_of(role).flat_map { |bar, (path, count)| faults_on(bar, path, count, locale) }

          expect(faults).to be_empty, faults.join("\n")
        end
      end
    end
  end
end
