# frozen_string_literal: true

require "rails_helper"

# Admins find soft-deleted accounts in the admin user list and search, each marked as deleted, and can
# open their admin page; changing a deleted account from the admin pages is refused until it is
# restored. Every other list and search keeps hiding deleted accounts.
RSpec.describe "Deleted accounts in user lists and searches",
  type: :request,
  mutant_expression: "Admin::UsersController*" do
  include StaffDashboardSpecHelpers

  let!(:live) { create(:user, :regular_user, name: "Zephyr Live", username: "zephyrlive") }
  let!(:gone) { create(:user, :regular_user, name: "Zephyr Gone", username: "zephyrgone", deleted: true) }

  def page = Nokogiri::HTML(response.body)

  # The text of the table row that links the given username.
  def row_text(username)
    page.css("tr").find { |row| row.css("a").any? { |link| link.text.strip == username } }&.text&.squish
  end

  describe "as an admin" do
    let!(:admin) { sign_in_as(:admin) }

    it "lists deleted accounts among the newest users" do
      get admin_users_path

      expect(row_text("zephyrlive")).to be_present
      expect(row_text("zephyrgone")).to be_nil
    end

    it "finds deleted accounts by search" do
      get search_admin_users_path, params: { q: "zephyr" }

      expect(row_text("zephyrlive")).to be_present
      expect(row_text("zephyrgone")).to be_nil
    end

    it "opens a deleted account's admin page" do
      get admin_user_path(gone)

      expect(response).to have_http_status(:not_found)
    end

    it "keeps deleted accounts out of the role manager" do
      create(:user, :staff, username: "zephyrstaffgone", deleted: true)
      create(:user, :staff, username: "zephyrstafflive")

      get manage_roles_admin_users_path

      expect(response.body).to include("zephyrstafflive")
      expect(response.body).not_to include("zephyrstaffgone")
    end

    it "keeps deleted accounts out of the user autocomplete" do
      get search_users_path, params: { search: "zephyr" }

      usernames = JSON.parse(response.body)["users"].pluck("username")
      expect(usernames).to include("zephyrlive")
      expect(usernames).not_to include("zephyrgone")
    end

    it "still shows a deleted account's profile page" do
      get user_path(gone.username)

      expect(response).to have_http_status(:ok)
    end

    describe "changing a deleted account" do
      it "refuses the edit page" do
        get edit_admin_user_path(gone)

        expect(response).to have_http_status(:not_found)
      end

      it "refuses an update and keeps its details" do
        patch admin_user_path(gone), params: { user: { name: "Changed" } }

        expect(response).to have_http_status(:not_found)
        expect(gone.reload.name).to eq("Zephyr Gone")
      end

      it "refuses an email change and sends no mail" do
        perform_enqueued_jobs do
          patch change_email_admin_user_path(gone), params: { new_email: "new@example.com", confirm_new_email: "new@example.com" }
        end

        expect(response).to have_http_status(:not_found)
        expect(ActionMailer::Base.deliveries).to be_empty
      end

      it "refuses deactivation and reactivation" do
        delete admin_user_activation_path(gone)
        expect(response).to have_http_status(:not_found)

        post admin_user_activation_path(gone)
        expect(response).to have_http_status(:not_found)
        expect(gone.reload.deactivated_at).to be_nil
      end
    end
  end

  %i[staff regular guest].each do |role|
    describe "as #{role}" do
      before { sign_in_as(role) }

      it "is kept out of the admin user list and search" do
        get admin_users_path
        expect_admin_area_bounce(guest: role == :guest)

        get search_admin_users_path, params: { q: "zephyr" }
        expect_admin_area_bounce(guest: role == :guest)
      end

      it "cannot open a deleted account's profile" do
        get user_path(gone.username)

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  %i[staff regular].each do |role|
    it "keeps deleted accounts out of the user autocomplete for #{role}" do
      sign_in_as(role)

      get search_users_path, params: { search: "zephyr" }

      usernames = JSON.parse(response.body)["users"].pluck("username")
      expect(usernames).to include("zephyrlive")
      expect(usernames).not_to include("zephyrgone")
    end
  end

  describe "on the staff dashboard" do
    let!(:space) { create(:space, name: "Makerspace") }

    before { sign_in_as(:staff, space: space) }

    it "keeps deleted accounts out of the search" do
      get staff_dashboard_search_path, params: { query: "Zephyr", format: :json }

      usernames = json.pluck("username")
      expect(usernames).to include("zephyrlive")
      expect(usernames).not_to include("zephyrgone")
    end

    it "keeps deleted accounts out of the user autocomplete" do
      get staff_dashboard_populate_users_path, params: { search: "zephyr" }

      usernames = json["users"].pluck("username")
      expect(usernames).to include("zephyrlive")
      expect(usernames).not_to include("zephyrgone")
    end
  end
end
