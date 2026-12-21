# frozen_string_literal: true

require "rails_helper"

# The password strength rules (nobspw_rails7) refuse a password in the language of the page: at sign-up, at a
# password change, at a reset, and for a password set in code (pword=) under the current locale.
RSpec.describe "Password strength messages",
  type: :request,
  mutant_expression: ["UsersController#create", "UsersController#change_password",
                      "UsersController#reset_password_confirmation", "User#pword="] do
  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user) }
  # Strong apart from the one rule each breaks: no word of a name, username or email.
  let(:weak) { { too_short: "Qz7#kP2v!", too_common: "qwertyuiop" } }

  messages = {
    en: { too_short: "is too short", too_common: "is too common" },
    fr: { too_short: "est trop court", too_common: "est trop courant" }
  }
  full_messages = {
    en: { too_short: "Your password was not changed: Password is too short.",
          too_common: "Your password was not changed: Password is too common." },
    fr: { too_short: "Votre mot de passe n'a pas été modifié : Mot de passe est trop court.",
          too_common: "Votre mot de passe n'a pas été modifié : Mot de passe est trop courant." }
  }

  before { block_external_http! }

  def sign_up(plain, locale)
    attrs = FactoryBot.attributes_for(:user, :regular_user, password: plain, name: "Pat Member")
    post users_path, params: { user: attrs, locale: locale }, as: :json
  end

  def change_password(plain, locale)
    post login_authentication_path, params: { username_email: user.username, password: password }
    patch change_password_user_path(user.username, locale: locale),
          params: { user: { old_password: password, password: plain, password_confirmation: plain } }
  end

  def reset_password(plain, locale)
    patch reset_password_confirmation_users_path(locale: locale),
          params: { token: user.generate_token_for(:password_reset), password: plain, password_confirmation: plain }
  end

  %i[en fr].each do |locale|
    context "in #{locale}" do
      %i[too_short too_common].each do |rule|
        message = messages.dig(locale, rule)

        it "refuses a #{rule} password at sign-up with \"#{message}\"" do
          expect { sign_up(weak[rule], locale) }.not_to change(User, :count)
          expect(response).to have_http_status(:unprocessable_content)
          expect(response.parsed_body["password"]).to eq([message])
        end

        it "refuses a #{rule} password at a password change with \"#{message}\"" do
          change_password(weak[rule], locale)
          expect(response).to have_http_status(:ok)
          expect(response.body).to include(message)
          expect(user.reload.authenticate_password(password)).to be(true)
        end

        it "refuses a #{rule} password at a reset with \"#{message}\"" do
          reset_password(weak[rule], locale)
          expect(response).to redirect_to(%r{/reset_password_form})
          expect(flash[:alert]).to eq(full_messages.dig(locale, rule))
          expect(user.reload.authenticate_password(password)).to be(true)
        end

        it "refuses a #{rule} password set in code (pword=) with \"#{message}\"" do
          I18n.with_locale(locale) do
            user.pword = weak[rule]
            expect(user.save).to be(false)
            expect(user.errors[:password]).to eq([message])
          end
        end
      end
    end
  end
end
