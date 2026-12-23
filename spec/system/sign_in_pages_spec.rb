# frozen_string_literal: true

require "rails_helper"

# The sign-in page after too many tries and the page that sends the confirmation email again, on a
# phone and on a laptop, in both languages.
RSpec.describe "Sign-in pages", type: :system do
  def laptop_width = 1280

  def expect_usable_on_a_phone
    expect(phone_problems("guest", Set.new)).to eq([])
  end

  def expect_fits_and_is_accessible(width)
    resize_to_width(width)
    expect(crossing_elements).to eq([])
    audit_accessibility
  end

  describe "after too many tries" do
    before do
      allow(RateLimitCounter).to receive(:increment).and_return(SessionsController::SIGN_IN_RATE_LIMIT[:to] + 1)
    end

    # js_errors: :allow, Chrome logs the 429 answer to the form as a SEVERE resource error.
    %w[en fr].each do |locale|
      it "shows the sign-in page with the reason (#{locale})", js_errors: :allow do
        visit login_path(locale: locale)

        on_phone do
          within("#login") do
            fill_in "username_email", with: "sam.example"
            fill_in "password", with: "not-a-real-password"
            find("input[type=submit]").click
          end

          expect(page).to have_css(".alert", text: I18n.t("saml.login.too_many_requests", locale: locale))
          expect(page).to have_field("username_email", with: "sam.example")
          expect(page).to have_field("password", with: "")
          expect_usable_on_a_phone
          audit_accessibility
        end
        expect_fits_and_is_accessible(laptop_width)
      end
    end
  end

  describe "sending the confirmation email again" do
    %w[en fr].each do |locale|
      it "takes the address and says what happens (#{locale})" do
        visit resend_email_confirmation_path(locale: locale)

        on_phone do
          expect(page).to have_css("h1", text: I18n.t("email_links.resend.heading", locale: locale))
          expect_usable_on_a_phone
          audit_accessibility

          fill_in I18n.t("email_links.resend_form.email", locale: locale), with: "sam@example.test"
          click_button I18n.t("email_links.resend_form.submit", locale: locale)

          expect(page).to have_css("#flash .alert", text: I18n.t("email_links.resend_form.sent", locale: locale))
          expect_usable_on_a_phone
        end
        expect_fits_and_is_accessible(laptop_width)
      end
    end
  end
end
