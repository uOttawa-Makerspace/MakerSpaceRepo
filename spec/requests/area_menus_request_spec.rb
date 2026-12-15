# frozen_string_literal: true

require "rails_helper"

# The development program menu and the staff area menu offer each user only the
# pages that user may open: every link in the menu answers 200 when followed.
# The admin-only pages stay refused to everyone else; only their links are hidden.
RSpec.describe "Development program and staff area menus", type: :request do
  include SpacesSpecHelpers

  let!(:space) { create(:space) }

  def sign_in_with_role(role)
    return nil if role == :guest

    trait = { regular: :regular_user, volunteer: :volunteer, staff: :staff, admin: :admin }.fetch(role)
    log_in!(create(:user, trait).tap { |user| StaffSpace.create!(user: user, space: space) if role == :staff })
  end

  def menu_paths(menu_id)
    Nokogiri::HTML(response.body).css("##{menu_id} a[href^='/']").map { |link| link["href"] }.uniq
  end

  def expect_every_link_opens(paths)
    paths.each do |path|
      get path
      expect(response).to have_http_status(:ok), "#{path} answered #{response.status} (#{response.location})"
    end
  end

  admin_only_links = {
    "new proficient project" => -> { new_proficient_project_path },
    "drop-off locations" => -> { admin_drop_off_locations_path }
  }

  describe "development program menu" do
    it "shows an admin the admin-only links, and every link opens" do
      sign_in_with_role(:admin)
      get orders_path
      paths = menu_paths("devprog-nav")
      expect(paths).to include(*admin_only_links.values.map { |path| instance_exec(&path) })
      expect_every_link_opens(paths)
    end

    %i[staff volunteer regular].each do |role|
      it "shows #{role} no admin-only link, and every link it shows opens" do
        sign_in_with_role(role)
        get orders_path
        paths = menu_paths("devprog-nav")
        expect(paths).to include(proficient_projects_path, orders_path)
        admin_only_links.each do |name, path|
          expect(paths).not_to include(instance_exec(&path)), "#{role} sees the #{name} link"
        end
        expect_every_link_opens(paths)
      end
    end

    it "keeps offering staff the proficient project requests" do
      sign_in_with_role(:staff)
      get orders_path
      expect(menu_paths("devprog-nav")).to include(requests_proficient_projects_path)
    end

    it "shows a guest on the program page no admin-only link" do
      get development_programs_path
      paths = menu_paths("devprog-nav")
      expect(paths).to include(proficient_projects_path)
      admin_only_links.each_value { |path| expect(paths).not_to include(instance_exec(&path)) }
    end

    %i[staff volunteer regular].each do |role|
      it "still refuses #{role} the admin-only pages behind those links" do
        sign_in_with_role(role)
        get new_proficient_project_path
        expect(response).to redirect_to(proficient_projects_path)
        get admin_drop_off_locations_path
        expect(response).to redirect_to("/")
      end
    end
  end

  describe "development program page link boxes" do
    def box_paths
      Nokogiri::HTML(response.body).css("#developmentIndex .linkBox a[href^='/']").map { |link| link["href"] }.uniq
    end

    %i[regular volunteer staff admin].each do |role|
      it "offers #{role} the list of all proficient projects, and every link it shows opens" do
        sign_in_with_role(role)
        get development_programs_path
        paths = box_paths
        expect(paths).to include(proficient_projects_path)
        expect_every_link_opens(paths)
      end
    end

    it "offers the requests and new project links to an admin, and requests only to staff" do
      sign_in_with_role(:admin)
      get development_programs_path
      expect(box_paths).to include(requests_proficient_projects_path, new_proficient_project_path)
      sign_in_with_role(:staff)
      get development_programs_path
      expect(box_paths).to include(requests_proficient_projects_path)
      expect(box_paths).not_to include(new_proficient_project_path)
    end
  end

  describe "staff area menu" do
    %i[staff admin].each do |role|
      it "shows #{role} only links that open" do
        sign_in_with_role(role)
        get staff_training_sessions_path
        paths = menu_paths("staffNavbarContent")
        expect(paths).to include(staff_dashboard_index_path, admin_locker_rentals_path, staff_tap_box_console_path)
        expect_every_link_opens(paths)
      end
    end

    %i[volunteer regular].each do |role|
      it "is not shown to #{role}, who is sent away from the staff area" do
        sign_in_with_role(role)
        get staff_training_sessions_path
        expect(response).to redirect_to(root_path)
        follow_redirect!
        expect(response.body).not_to include("staffNavbarContent")
      end
    end
  end
end
