# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Settings pages", type: :request, mutant_expression: "SettingsController*" do
  before do
    block_external_http!
    post login_authentication_path, params: { username_email: create(:user, :regular_user).username, password: "asa32A353#" }
  end

  it "words the account settings page and its sidebar in English" do
    get settings_admin_path

    expect(response).to have_http_status(:ok)
    page = Capybara.string(response.body)
    expect(page).to have_title("Settings | MakerRepo")
    expect(page).to have_link("Edit Settings", href: settings_profile_path)
    expect(page).to have_link("Account Settings", href: settings_admin_path)
    expect(page).to have_link("View Public Profile")
    expect(page).to have_css("h6", text: "Change Password")
    expect(page).to have_field("Current Password", count: 2)
    expect(page).to have_field("New Password")
    expect(page).to have_field("Confirm")
    expect(page).to have_button("Update Password")
    expect(page).to have_css("h6", text: "Change Email")
    expect(page).to have_field("New Email Address", placeholder: "name@example.com")
    expect(page).to have_field("Confirm Email", placeholder: "name@example.com")
    expect(page).to have_button("Update Email")
  end

  it "words the account settings page and its sidebar in French" do
    get settings_admin_path(locale: "fr")

    expect(response).to have_http_status(:ok)
    page = Capybara.string(response.body)
    expect(page).to have_title("Paramètres | MakerRepo")
    expect(page).to have_link("Modifier les paramètres")
    expect(page).to have_link("Paramètres du compte")
    expect(page).to have_link("Voir le profil public")
    expect(page).to have_css("h6", text: "Changer le mot de passe")
    expect(page).to have_field("Mot de passe actuel", count: 2)
    expect(page).to have_field("Nouveau mot de passe")
    expect(page).to have_button("Mettre à jour le mot de passe")
    expect(page).to have_css("h6", text: "Changer l'adresse courriel")
    expect(page).to have_field("Nouvelle adresse courriel", placeholder: "nom@example.com")
    expect(page).to have_field("Confirmer l'adresse courriel")
    expect(page).to have_button("Mettre à jour l'adresse courriel")
    expect(response.body).not_to include("Change Email", "Edit Settings", "View Public Profile")
  end
end
