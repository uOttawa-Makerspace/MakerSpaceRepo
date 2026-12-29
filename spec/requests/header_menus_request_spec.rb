# frozen_string_literal: true

require "rails_helper"

# What every menu of the header bars holds for each role: each entry's text, and where it goes. A
# link is [text, address], a button is [text, method, action and values it posts], a line between
# entries is "---".
RSpec.describe "Header menus", type: :request do
  # The bars of a page. The development program home page draws its area bar in the page, under the header.
  bars = { main: "#site-header > nav:not(.navbar-staff)", area: "nav.navbar-staff" }

  let!(:space) { create(:space, name: "Lab") }
  let!(:electronics) { create(:sub_space, name: "Electronics", space:) }
  let!(:quiet_room) { create(:sub_space, name: "Quiet room", space:) }

  def sign_in(role)
    return if role == :guest

    trait = { member: :regular_user, volunteer: :volunteer_with_volunteer_program }.fetch(role, role)
    log_in!(create(:user, trait, username: "kim", space:))
  end

  # The menus of one bar of a page, by the text that opens each.
  define_method(:menus_on) do |path, bar|
    get path
    expect(response).to have_http_status(:ok), "#{path} answered #{response.status}"
    menus_of(Nokogiri::HTML(response.body).css("#{bars.fetch(bar)} .nav-item.dropdown"))
  end

  def menus_of(menus)
    menus.to_h do |menu|
      [menu.at_css("> a").text.squish, menu.css("> .dropdown-menu > *").map { |entry| describe_entry(entry) }]
    end
  end

  def describe_entry(entry)
    return "---" if entry["class"] == "dropdown-divider"
    return [entry.text.squish, entry["href"]] if entry.name == "a"

    describe_button(entry)
  end

  def describe_button(form)
    values = form.css("input[type='hidden']").to_h { |input| [input["name"], input["value"]] }
    method = values.delete("_method") || form["method"]
    values.delete("authenticity_token")
    sent = values.map { |name, value| " #{name}=#{value}" }.join
    [form.at_css("button").text.squish, "#{method} #{form['action']}#{sent}"]
  end

  def projects_menu(signed_in: true, staff: false)
    [
      ["Explore", "/explore"],
      (["New Project", new_repository_path("kim")] if signed_in),
      ["Become A Client", "/project_proposals/new"],
      (["Project Proposals", "/project_proposals"] if staff)
    ].compact
  end

  def involvement_menu
    [
      ["Get Involved", get_involved_path],
      ["Workshops", "https://simpli.events/u/uottawaceed"],
      ["Join A Team", "https://www.uottawa.ca/faculty-engineering/student-experience/competitive-teams"],
      ["Volunteer Program", volunteers_path],
      ["Development Program", development_programs_path],
      ["Design Day", "https://designday.makerepo.com/"],
      ["Makerlaunch",
       "https://www.uottawa.ca/about-us/makerlaunch-boosting-engineering-entrepreneurs"]
    ]
  end

  def resources_menu
    [
      ["Resources", resources_path],
      ["CEED Wiki", "https://wiki.makerepo.com/wiki/Main_Page"],
      ["MakerStore", "https://makerstore.ca/"],
      ["MakerRoom", sub_space_booking_index_path]
    ]
  end

  def top_menus(**projects)
    { "Projects" => projects_menu(**projects), "Get Involved" => involvement_menu, "Resources" => resources_menu }
  end

  def sign_out
    ["Sign Out", "delete #{perform_logout_path}"]
  end

  def previews
    [
      "---",
      ["View as staff", "post #{role_preview_path} role=staff"],
      ["View as a regular user", "post #{role_preview_path} role=regular_user"],
      "---"
    ]
  end

  def staff_profile_menu
    [["Profile", user_path("kim")], ["Staff Area", staff_dashboard_index_path], sign_out]
  end

  def coupons_menu
    [["Redeem a coupon", new_discount_code_path], ["My coupons", discount_codes_path]]
  end

  def badges_menu
    [["All Badges", all_badges_development_programs_path], "---", ["Search Earned Badges", badges_path]]
  end

  def room_menus
    { "Lab" => [["Electronics", sub_space_booking_index_path(room: electronics.id)],
                ["Quiet room", sub_space_booking_index_path(room: quiet_room.id)]] }
  end

  def work_calendar_menus
    { "Work Calendar" => [["My Unavailabilities", staff_unavailabilities_path],
                          ["My Work Schedule", staff_my_calendar_index_path]] }
  end

  def staff_volunteer_menus
    {
      "Calendar" => [["Calendar", calendar_volunteers_path],
                     ["Next Shadowing Shifts", shadowing_shifts_volunteers_path],
                     ["Add Shadowing Shifts", new_event_volunteers_path]],
      "Tasks" => [["New Task", new_volunteer_task_path], ["Tasks", volunteer_tasks_path]],
      "Announcements" => [["New Announcement", new_announcement_path], ["Announcements", announcements_path]],
      "Lists" => [["List of Emails", emails_volunteers_path],
                  ["List of Users in Program", volunteer_list_volunteers_path],
                  ["Volunteer Hours", volunteer_hour_per_user_volunteer_hours_path]]
    }
  end

  def staff_development_menus
    {
      "Proficient projects" => [["All proficient projects", proficient_projects_path], "---",
                                ["Requests", requests_proficient_projects_path]],
      "Badges" => badges_menu,
      "Coupons" => coupons_menu
    }
  end

  def expect_area_bars(menus_by_path)
    menus_by_path.each { |path, menus| expect(menus_on(path, :area)).to eq(menus), "the bar of #{path}" }
  end

  # The area bars a staff member and an admin both have, with what each holds for staff.
  def staff_area_bars
    { staff_dashboard_index_path => work_calendar_menus,
      volunteer_tasks_path => staff_volunteer_menus,
      development_programs_path => staff_development_menus,
      sub_space_booking_index_path => room_menus }
  end

  # What a staff member is offered: also what an admin is offered while previewing as staff.
  def expect_the_staff_menus
    expect(menus_on(root_path, :main)).to eq(top_menus(staff: true).merge("kim" => staff_profile_menu))
    expect_area_bars(staff_area_bars)
    expect_area_bars(assign_locker_locker_rentals_path => admin_area_menus.merge("General" => general_menu.first(5)))
  end

  it "offers a guest the top menus and the coupons" do
    expect(menus_on(root_path, :main)).to eq(top_menus(signed_in: false))
    expect(menus_on(development_programs_path, :area)).to eq("Coupons" => coupons_menu)
  end

  it "offers a member their profile, the coupons and the rooms" do
    sign_in(:member)

    profile = [["Profile", user_path("kim")], sign_out]
    expect(menus_on(root_path, :main)).to eq(top_menus.merge("kim" => profile))
    expect(menus_on(development_programs_path, :area)).to eq("Coupons" => coupons_menu)
    expect(menus_on(sub_space_booking_index_path, :area)).to eq(room_menus)
  end

  it "offers a volunteer the volunteer calendar and the badges" do
    sign_in(:volunteer)

    profile = [["Profile", user_path("kim")], sign_out]
    calendar = [["Calendar", calendar_volunteers_path],
                ["Next Shadowing Shifts", shadowing_shifts_volunteers_path]]
    expect(menus_on(root_path, :main)).to eq(top_menus.merge("kim" => profile))
    expect(menus_on(volunteer_tasks_path, :area)).to eq("Calendar" => calendar)
    expect(menus_on(development_programs_path, :area)).to eq("Badges" => badges_menu, "Coupons" => coupons_menu)
    expect(menus_on(sub_space_booking_index_path, :area)).to eq(room_menus)
  end

  it "offers staff the staff menus" do
    sign_in(:staff)

    expect_the_staff_menus
  end

  it "offers an admin previewing as staff what staff are offered" do
    sign_in(:admin)
    post role_preview_path, params: { role: "staff" }

    expect_the_staff_menus
  end

  it "offers an admin every menu" do
    sign_in(:admin)

    profile = [["Profile", user_path("kim")], ["Admin Area", admin_settings_path],
               ["Staff Area", staff_dashboard_index_path], *previews, sign_out]
    expect(menus_on(root_path, :main)).to eq(top_menus(staff: true).merge("kim" => profile))
    expect_area_bars(staff_area_bars.merge(development_programs_path => admin_development_menus,
                                           admin_announcements_path => admin_area_menus))
  end

  def admin_development_menus
    {
      "Learning area" => [["New learning module", new_learning_area_path], "---",
                          ["All learning modules", learning_area_index_path]],
      "Proficient projects" => [["All proficient projects", proficient_projects_path], "---",
                                ["Requests", requests_proficient_projects_path],
                                ["New proficient project", new_proficient_project_path],
                                ["Drop-Off Locations", admin_drop_off_locations_path]],
      "Badges" => badges_menu,
      "Kits" => [["Kits", project_kits_path], ["Create a kit", new_project_kit_path]],
      "Coupons" => [*coupons_menu, "---", ["Manage all coupons", coupon_codes_path]],
      "Videos" => [["New video", new_video_path], ["All videos", videos_path]]
    }
  end

  def admin_area_menus
    {
      "General" => general_menu,
      "PowerBI" => powerbi_menu,
      "Trainings" => [["Trainings", admin_trainings_path], ["Training Sessions", admin_training_sessions_path],
                      "---", ["Skills", admin_skills_path], "---", ["Questions", questions_path]],
      "Spaces" => [["Spaces", admin_spaces_path], ["Teams", admin_teams_path], ["Contact", admin_contact_infos_path]],
      "Staff Management" => staff_management_menu
    }
  end

  def general_menu
    [["Settings", admin_settings_path], ["University Programs", admin_uni_programs_index_path],
     ["Membership Tiers", admin_memberships_path], ["Integrations health", admin_integration_health_path],
     ["Error lookup", admin_recorded_errors_path], ["Users", admin_users_path],
     ["Change history", admin_admin_changes_path], ["New features", admin_new_features_path]]
  end

  def powerbi_menu
    reports = "https://app.powerbi.com/groups/3df040eb-6bde-4bfa-ab91-91b27146e4b0/reports"
    query = "07d82f58c8990431a498?experience=power-bi&clientSideAuth=0"
    [["Visitors", "#{reports}/0eed48b8-26d6-4b34-856e-6c7780a056d1/#{query}"],
     ["Certifications", "#{reports}/55c3f373-a6c4-4be2-bb85-ae5b0fd4e523/#{query}"]]
  end

  def staff_management_menu
    [["Roles", manage_roles_admin_users_path], ["Add New Staff", admin_add_new_staff_index_path], "---",
     ["Calendar", admin_calendar_index_path], "---", ["Keys", admin_keys_path],
     ["Key Requests", requests_admin_keys_path], ["Key Transactions", admin_key_transactions_path]]
  end

  it "adds the locker rentals to the resources when lockers are on" do
    LockerOption.lockers_enabled = true

    expect(menus_on(root_path, :main)["Resources"]).to eq(resources_menu + [["Locker rentals", locker_rentals_path]])
  end
end
