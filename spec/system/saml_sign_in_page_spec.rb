# frozen_string_literal: true

require "rails_helper"

# The sign-in page the wikis send people to. The page crawl skips it (it needs a SAML request), so
# its phone and accessibility checks are here.
RSpec.describe "The wiki sign-in page", type: :system do
  include SamlAuthnRequestHelper

  let(:user) { create(:user, :regular_user) }

  def sign_in_page = "/saml/auth?#{{ SAMLRequest: authn_request }.to_query}"

  def expect_usable_on_a_phone
    expect(phone_problems("guest", Set.new)).to eq([])
    audit_accessibility
  end

  it "changes the language with a tap on a phone, and stays on the sign-in page" do
    visit sign_in_page

    on_phone do
      expect_usable_on_a_phone
      click_button I18n.t("name", locale: :fr)

      expect(page).to have_css("html[lang='fr']")
      expect(page).to have_current_path(sign_in_page)
      expect_usable_on_a_phone
      click_button I18n.t("name", locale: :en)
      expect(page).to have_css("html[lang='en']")
    end
  end

  it "passes the checks on a phone after a refused sign-in and when signed in" do
    visit sign_in_page
    on_phone do
      fill_in "username", with: user.username
      fill_in "password", with: "not-the-password"
      click_button I18n.t("saml.login.sign_in", locale: :en)

      expect(page).to have_css(".alert")
      expect_usable_on_a_phone
    end

    log_in_as(user)
    visit sign_in_page
    on_phone do
      expect(page).to have_button(I18n.t("saml.login.use_this_account", locale: :en))
      expect_usable_on_a_phone
    end
  end

  it "leaves space between the line above the message of a refused sign-in and its box" do
    visit sign_in_page
    fill_in "username", with: user.username
    fill_in "password", with: "not-the-password"
    click_button I18n.t("saml.login.sign_in", locale: :en)
    expect(page).to have_css(".alert")

    gap = page.evaluate_script("document.querySelector('.alert').getBoundingClientRect().top - " \
                               "document.querySelector('.help').getBoundingClientRect().bottom")
    expect(gap).to be >= 16
  end
end
