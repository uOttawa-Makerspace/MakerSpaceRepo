# frozen_string_literal: true

require "rails_helper"

# The ways an admin reaches the pages about accounts without typing an address: the admin area's menu and a member's
# profile.
RSpec.describe "Links to the admin pages about accounts", type: :request do
  include ContentSpecHelpers

  let(:member) { create(:user, :regular_user, username: "linkedmember") }

  def links = response.parsed_body.css("a[href]").to_h { |link| [link["href"], link.text.squish] }

  describe "the admin area's General menu" do
    let(:menu) do
      response.parsed_body.css("[aria-labelledby=navbarDropdownGeneral] a").to_h { |link| [link["href"], link.text] }
    end

    { en: ["Users", "Change history"], fr: ["Utilisateurs", "Historique des modifications"] }.each do |locale, labels|
      it "names the users page and the change history (#{locale})" do
        content_sign_in_as(:admin)
        get admin_recorded_errors_path(locale: locale)

        expect(menu.values_at(admin_users_path, admin_admin_changes_path)).to eq(labels)
      end
    end

    it "does not name them to staff, who see the menu when they assign a locker" do
      content_sign_in_as(:staff)
      get assign_locker_locker_rentals_path

      expect(menu).to have_key(admin_settings_path)
      expect(menu.keys & [admin_users_path, admin_admin_changes_path]).to be_empty
    end
  end

  describe "a member's profile" do
    it "leads an admin to the inspection of that member" do
      content_sign_in_as(:admin)
      get user_path(member.username)

      expect(links[admin_user_inspection_path(member)]).to eq("Inspect access")
    end

    %i[regular staff].each do |role|
      it "does not offer it to #{role}" do
        content_sign_in_as(role)
        get user_path(member.username)

        expect(response).to have_http_status(:ok)
        expect(links).not_to have_key(admin_user_inspection_path(member))
      end
    end
  end
end
