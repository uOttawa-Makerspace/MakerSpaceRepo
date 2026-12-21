# frozen_string_literal: true

require "rails_helper"

# Every staff list of people sorts by name ignoring case, then by id for people with the same name.
# The four names below sort differently when case counts, so each page proves the case-insensitive
# order and, for "quill mia" (created first) and "Quill Mia", the id tiebreak.
RSpec.describe "Staff lists of people sorted by name", type: :request do
  include SpacesSpecHelpers

  def names_in_order = ["quill adam", "quill mia", "Quill Mia", "Quill Zed"]

  # Creates the people in an order that is neither the name order nor the binary order.
  def create_people(*traits, **attrs)
    ["quill mia", "Quill Mia", "quill adam", "Quill Zed"].map do |name|
      create(:user, *traits, name: name, **attrs)
    end
  end

  def expect_names_in_order(body = response.body, names = names_in_order)
    positions = names.map { |name| body.index(name) }
    expect(positions).to all(be_present)
    expect(positions).to eq(positions.sort), "expected #{names} in this order, got positions #{positions}"
  end

  # For pages that show a name capitalised (so "mia" and "Mia" look alike): the order of the profile
  # links, in the order create_people made the people (mia, Mia, adam, Zed) -> adam, mia, Mia, Zed.
  def expect_profile_links_in_name_order(people)
    mia, upper_mia, adam, zed = people
    positions = [adam, mia, upper_mia, zed].map { |user| response.body.index(%(href="#{user_path(user.username)}")) }
    expect(positions).to all(be_present)
    expect(positions).to eq(positions.sort)
  end

  context "as an admin" do
    let!(:admin) { sign_in_as(:admin, name: "Zzz Signed In") }

    it "lists the admins on the roles page by name" do
      create_people(:admin)
      get manage_roles_admin_users_path
      expect(response).to have_http_status(:ok)
      expect_names_in_order
    end

    it "lists the staff on the roles page by name" do
      create_people(:staff)
      get manage_roles_admin_users_path
      expect_names_in_order
    end

    it "lists the volunteers on the roles page by name" do
      create_people(:volunteer_with_volunteer_program)
      get manage_roles_admin_users_path
      expect_names_in_order
    end

    it "offers the admins as space managers by name" do
      create_people(:admin)
      get edit_admin_space_path(create(:space))
      expect(response).to have_http_status(:ok)
      expect_names_in_order
    end

    it "offers admins and staff for a key by name" do
      create_people(:staff)
      get admin_key_assign_path(create(:key, :regular_key_type, :inventory_status, space: create(:space), number: 5))
      expect(response).to have_http_status(:ok)
      expect_names_in_order
    end

    it "offers the admins as key supervisors by name on the new and edit forms" do
      create_people(:admin)
      get new_admin_key_path
      expect_names_in_order
      get edit_admin_key_path(create(:key, :regular_key_type, :inventory_status, space: create(:space), number: 6))
      expect_names_in_order
    end

    it "lists a team's members by name" do
      team = Team.create!(name: "Sorted")
      TeamMembership.create!(team: team, user: admin, role: :captain)
      create_people(:regular_user).each { |u| TeamMembership.create!(team: team, user: u, role: :regular_member) }
      get admin_team_path(team)
      expect_names_in_order
    end

    it "offers a team's members as captain by name" do
      team = Team.create!(name: "Sorted")
      TeamMembership.create!(team: team, user: admin, role: :captain)
      create_people(:regular_user).each { |u| TeamMembership.create!(team: team, user: u, role: :regular_member) }
      get edit_admin_team_path(team)
      expect_names_in_order
    end

    context "with a team whose members include a deleted account and a membership without a user" do
      let!(:team) do
        Team.create!(name: "Sorted").tap { |t| TeamMembership.create!(team: t, user: admin, role: :captain) }
      end
      let!(:gone) do
        create(:user, :regular_user, name: "Gone Member").tap do |user|
          TeamMembership.create!(team: team, user: user, role: :regular_member)
          user.update!(deleted: true)
        end
      end
      let!(:kept) do
        create(:user, :regular_user, name: "Kept Member").tap do |user|
          TeamMembership.create!(team: team, user: user, role: :regular_member)
        end
      end

      before { TeamMembership.new(team: team, role: :regular_member).save!(validate: false) }

      it "shows the team without the deleted member" do
        get admin_team_path(team)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Kept Member")
        expect(response.body).not_to include("Gone Member")
      end

      it "offers the team's live members as captain without the deleted one" do
        get edit_admin_team_path(team)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Kept Member")
        expect(response.body).not_to include("Gone Member")
      end
    end

    it "lists the volunteers by name, each once" do
      people = create_people(:volunteer_with_volunteer_program)
      get volunteer_list_volunteers_path
      expect(response).to have_http_status(:ok)
      expect_profile_links_in_name_order(people)
      expect(controller.instance_variable_get(:@active_volunteers).map(&:id)).to match_array(people.map(&:id))
    end

    it "offers the staff as instructors by name on the new training session page" do
      create_people(:staff)
      admin.update!(space_id: create(:space).id)
      get new_staff_training_session_path
      expect(response).to have_http_status(:ok)
      expect_names_in_order
    end

    it "offers the staff as trainers by name on a training session page" do
      create_people(:staff)
      get staff_training_session_path(create(:training_session, user: admin))
      expect(response).to have_http_status(:ok)
      expect_names_in_order
    end

    it "lists the volunteers with hours by name, each once" do
      people = create_people(:volunteer_with_volunteer_program)
      people.each { |volunteer| 2.times { create(:volunteer_hour, :not_processed, user_id: volunteer.id) } }
      get volunteer_hour_per_user_volunteer_hours_path
      expect(response).to have_http_status(:ok)
      expect_profile_links_in_name_order(people)
      expect(controller.instance_variable_get(:@users_with_volunteer_hours).map(&:id)).to match_array(people.map(&:id))
    end

    it "offers the trainers of the sessions by name, each once and deleted accounts included" do
      trainers = create_people(:staff)
      trainers.last.update!(deleted: true)
      trainers.each { |trainer| 2.times { create(:training_session, user: trainer) } }
      get admin_training_sessions_path
      expect(response).to have_http_status(:ok)
      expect_names_in_order
      expect(controller.instance_variable_get(:@trainers).map(&:id)).to match_array(trainers.map(&:id))
    end
  end

  context "as staff" do
    let!(:staff) { sign_in_as(:staff, name: "Zzz Signed In") }

    it "offers the users who may rent a locker by name" do
      create_people(:regular_user)
      get assign_locker_locker_rentals_path
      expect(response).to have_http_status(:ok)
      expect_names_in_order
    end
  end
end
