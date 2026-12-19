# frozen_string_literal: true

require "rails_helper"

# An account that kept a uOttawa student, faculty or staff identity from before the proof rule, with no
# confirmed @uottawa.ca email, sees a notice on its profile settings and on the membership purchase page.
# The notice says how to confirm one and links to Account Settings, where the email change is.
RSpec.describe "uOttawa email notice",
  type: :request,
  mutant_expression: ["SettingsController*", "MembershipsController*"] do
  let(:notice) { "section[aria-labelledby='uottawa-proof-notice-title']" }

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
  end

  def html = Nokogiri::HTML(response.body)

  # The identity is stored as an account from before the rule holds it.
  def unproven_internal(identity = "staff_member")
    create(:user, :regular_user, email: "member#{SecureRandom.hex(3)}@example.com").tap do |user|
      user.update_columns(identity: identity)
    end
  end

  [:settings_profile_path, :your_memberships_memberships_path].each do |route|
    describe route.to_s do
      it "shows the notice to an internal account without a confirmed uOttawa email, linking to Account Settings" do
        log_in!(unproven_internal)

        get public_send(route)

        expect(response).to have_http_status(:ok)
        section = html.at_css(notice)
        expect(section).to be_present
        expect(section.at_css("#uottawa-proof-notice-title").text.squish).to eq("Confirm your uOttawa email address")
        expect(section.text.squish).to include("you are a staff member at uOttawa", "confirmed @uottawa.ca email address")
        expect(section.at_css("a.alert-link")["href"]).to eq(settings_admin_path)
      end

      it "shows the notice in French" do
        log_in!(unproven_internal("undergrad"))

        get public_send(route, locale: "fr")

        section = html.at_css(notice)
        expect(section.at_css("#uottawa-proof-notice-title").text.squish).to eq("Confirmez votre adresse courriel uOttawa")
        expect(section.text.squish).to include("vous êtes un étudiant de premier cycle de uOttawa",
                                               "adresse courriel @uottawa.ca confirmée")
        expect(section.at_css("a.alert-link").text.squish).to eq("Aller aux paramètres du compte")
      end

      it "does not show the notice to an internal account with a confirmed uOttawa email" do
        proven = create(:user, :regular_user, email: "prof#{SecureRandom.hex(3)}@uottawa.ca")
        proven.update_columns(identity: "faculty_member")
        log_in!(proven)

        get public_send(route)

        expect(response).to have_http_status(:ok)
        expect(html.at_css(notice)).to be_nil
      end

      it "does not show the notice to a community member" do
        log_in!(create(:user, :regular_user, identity: "community_member", email: "member@example.com"))

        get public_send(route)

        expect(response).to have_http_status(:ok)
        expect(html.at_css(notice)).to be_nil
      end
    end
  end
end
