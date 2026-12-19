# frozen_string_literal: true

require "rails_helper"

# In the browser, the sign-up form states the password rules under the password field before anything is sent, and
# a password the rules refuse brings the form back with the reason beside the field, in the language of the page.
RSpec.describe "Sign-up password rules", type: :system do
  def fill_sign_up(password)
    fill_in "user_name", with: "Pat Member"
    fill_in "user_email", with: "pat.member@example.com"
    fill_in "user_username", with: "patmember"
    fill_in "user_password", with: password
    fill_in "user_password_confirmation", with: password
    find("#user_gender option[value='Female']").select_option
    find("#user_identity_community_member").click
    find("#user_read_and_accepted_waiver_form").click
    find("form.form input[type=submit]").click
  end

  it "shows the rules under the password field and links them to it" do
    visit new_user_path
    expect(page).to have_css("#user_password_hint", text: "Use 10 to 256 characters")
    expect(page).to have_css("#user_password[aria-describedby='user_password_hint']")
  end

  { "en" => "is too short", "fr" => "est trop court" }.each do |locale, message|
    # The refused form answers 422, which Chrome logs as a failed resource.
    it "brings the form back with the reason beside a 9-character password in #{locale}", js_errors: :allow do
      visit new_user_path(locale: locale)
      fill_sign_up("Qz7#kP2v!")

      expect(page).to have_css("#user_password_error.invalid-feedback", text: message)
      expect(page).to have_css("#user_password[aria-invalid='true']" \
                               "[aria-describedby='user_password_hint user_password_error']")
      expect(page).to have_css("#user_password_hint")
      expect(User.find_by(username: "patmember")).to be_nil
    end
  end
end
