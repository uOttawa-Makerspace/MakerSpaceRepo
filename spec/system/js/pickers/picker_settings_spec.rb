# frozen_string_literal: true

require "rails_helper"

# The settings each page's searchable pickers (TomSelect) are built with: the
# options, plugins and whether they search the server as the user types. Read
# from the live picker in the browser, so they hold however the page builds it.
RSpec.describe "Picker settings", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }

  # What TomSelect uses when a page gives no setting of its own.
  def defaults(changes = {})
    {
      "allowEmptyOption" => false, "closeAfterSelect" => nil, "create" => nil, "hideSelected" => false,
      "labelField" => "text", "load" => "undefined", "maxItems" => 1, "maxOptions" => 50,
      "openOnFocus" => true, "persist" => true, "placeholder" => nil, "plugins" => [],
      "searchField" => ["text"], "searchOnKeyUp" => nil, "searchPlaceholder" => nil,
      "sortField" => "$order", "valueField" => "value"
    }.merge(changes)
  end

  # A list searched by name, all of its options shown.
  def name_search(changes = {})
    defaults("labelField" => "name", "maxOptions" => nil, "searchField" => ["name"],
             "searchOnKeyUp" => true, "valueField" => "id").merge(changes)
  end

  # The user search of the staff dashboard, print failed form and repository page.
  def user_search(placeholder)
    defaults("labelField" => "name", "load" => "function", "searchField" => [], "searchOnKeyUp" => true,
             "searchPlaceholder" => "Choose User...", "valueField" => "id", "placeholder" => placeholder)
  end

  def skills
    defaults("create" => true, "hideSelected" => true, "maxItems" => nil, "persist" => false,
             "plugins" => ["remove_button"], "sortField" => "text")
  end

  def team_captain
    defaults("labelField" => "username", "load" => "function", "maxOptions" => 5, "searchField" => ["username"],
             "searchOnKeyUp" => true, "searchPlaceholder" => "Add Team Captain...", "valueField" => "id")
  end

  # The picker's settings, its plugins and whether it searches the server.
  def picker_settings(id)
    expect(page).to have_css("##{id}.tomselected", visible: :all)
    page.evaluate_script(<<~JS)
      (() => {
        const ts = document.getElementById(#{id.to_json}).tomselect;
        const keys = #{(defaults.keys - %w[plugins load]).to_json};
        const chosen = Object.fromEntries(keys.map((k) => [k, ts.settings[k] ?? null]));
        chosen.plugins = Object.keys(ts.plugins.loaded).sort();
        chosen.load = typeof ts.settings.load;
        return chosen;
      })()
    JS
  end

  def expect_pickers(path, expected)
    visit path
    expected.each { |id, settings| expect(picker_settings(id)).to match(settings), id }
  end

  it "builds the pickers of the admin pages with their own settings" do
    create(:job_type)
    space = create(:space)
    create(:printer_type, :UM2P)
    team = Team.create!(name: "Robots")
    TeamMembership.create!(team: team, user: create(:user, :regular_user), role: :captain)
    log_in_as(admin)

    expect_pickers(new_admin_job_option_path, "job_type_ids_option" => defaults("hideSelected" => true, "maxItems" => nil))
    expect_pickers(edit_admin_space_path(space), "space-manager-select" => name_search)
    expect_pickers(admin_add_new_staff_index_path, "new_staff_select" => defaults(
      "closeAfterSelect" => false, "hideSelected" => true, "labelField" => "name", "load" => "function",
      "maxItems" => nil, "placeholder" => "Choose User...", "plugins" => ["remove_button"],
      "searchField" => "name", "valueField" => "id"
    ))
    expect_pickers(new_project_kit_path, "kit_user_select" => defaults(
      "labelField" => "name", "load" => "function", "maxOptions" => 5, "placeholder" => "Choose User...",
      "searchField" => ["name"], "searchOnKeyUp" => true, "valueField" => "id"
    ))
    expect_pickers(new_staff_training_session_path(space_id: space.id),
                   "user_id" => defaults("placeholder" => "Select a user", "plugins" => ["remove_button"]))
    expect_pickers(new_admin_team_path, "search_users_add" => team_captain)
    expect_pickers(admin_team_path(team), "search_users_add" => team_captain)
    expect_pickers(edit_admin_team_path(team), "edit_captain_select" => name_search)
    expect_pickers(new_admin_training_path, "training_list_of_skills_en" => skills, "training_list_of_skills_fr" => skills)
    expect_pickers(new_admin_contact_info_path, "contact_info_space_id" => defaults(
      "create" => true, "persist" => false, "plugins" => %w[clear_button remove_button restore_on_backspace]
    ))
    expect_pickers(new_project_proposal_path, "project_proposal_categories" => defaults(
      "hideSelected" => true, "maxItems" => 5, "placeholder" => "Select a category...", "plugins" => ["remove_button"]
    ))
    expect_pickers(new_question_path, "questions_trainings" => defaults(
      "hideSelected" => true, "maxItems" => nil, "plugins" => ["clear_button"]
    ))
    expect_pickers(new_learning_area_path, "learning_module_subskill" => defaults(
      "create" => true, "placeholder" => "Select or type a new subskill...", "plugins" => ["remove_button"]
    ))
    expect_pickers(printers_path, "remove_printer" => defaults("placeholder" => "Select a printer..."))
    expect_pickers(staff_printers_updates_printers_path, "print_failed_message_username" => user_search(""))
  end

  it "builds the pickers of the staff pages with their own settings" do
    space = create(:space)
    log_in_as(create(:user, :staff, space: space))

    expect_pickers(new_key_request_path,
                   "supervisor-select" => name_search("placeholder" => "Choose Supervisor..."),
                   "space-select" => name_search("placeholder" => "Choose Space..."))
    expect_pickers(staff_dashboard_index_path,
                   "user_dashboard_select" => user_search(a_string_starting_with(" Search for users")))
  end

  it "builds the owner search of a repository page with its own settings" do
    owner = create(:user, :regular_user)
    repository = create(:repository, owner: owner, user_id: owner.id)
    log_in_as(owner)

    expect_pickers(repository_path(user_username: owner.username, id: repository.id),
                   "repo_owner_owner_username" => user_search("Search by Username..."))
  end
end
