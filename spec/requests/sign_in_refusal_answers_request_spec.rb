# frozen_string_literal: true

require "rails_helper"

# What a refused sign-in answers: the words a person reads in English on the site's sign-in page and on the one the
# wikis send people to, and the exact bytes programs read, which stay the same when the request asks for French.
RSpec.describe "Refused sign-in answers", type: :request do
  include SamlAuthnRequestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user) }
  let(:support) { "uottawa.makerepo@gmail.com" }

  before do
    block_external_http!
    freeze_time
  end

  def lock(until_time)
    user.update_columns(locked: true, locked_until: until_time, auth_attempts: 5)
    user
  end

  def unconfirmed = create(:user, :regular_user_not_confirmed)

  def deactivated = create(:user, :regular_user, deactivated_at: Time.current)

  def site_sign_in(name, typed = password, **options)
    post login_authentication_path, params: { username_email: name, password: typed }, **options
  end

  def wiki_post(extra)
    post "/saml/auth", params: { SAMLRequest: authn_request }.merge(extra)
  end

  def wiki_sign_in(name, typed = password, **extra)
    wiki_post({ submit: "sign_in", username: name, password: typed }.merge(extra))
  end

  def alert = Nokogiri::HTML(response.body).at_css(".alert")

  def alert_text = alert.text.squish

  describe "the English words on the site's sign-in page" do
    def expect_refusal(status, text)
      expect(response).to have_http_status(status)
      expect(alert_text).to eq(text)
    end

    locked_text = "Your account has been locked due to too many failed login attempts. Use the unlock link in your " \
                  "email, or contact an administrator to unlock your account"

    it "says the same for a wrong password and for an unknown account" do
      site_sign_in(user.username, "wrong")
      expect_refusal(:unprocessable_content, "Incorrect username, email or password.")
      expect(user.reload.auth_attempts).to eq(1)

      site_sign_in("nobody-here")
      expect_refusal(:unprocessable_content, "Incorrect username, email or password.")
    end

    it "says how long a timed lock lasts" do
      site_sign_in(lock(5.minutes.from_now).username)
      expect_refusal(:unprocessable_content, "#{locked_text} or wait 5 minutes.")
    end

    it "names no wait for an admin lock" do
      site_sign_in(lock(nil).username)
      expect_refusal(:unprocessable_content, "#{locked_text}.")
    end

    it "asks an unconfirmed account to confirm" do
      site_sign_in(unconfirmed.username)
      expect_refusal(:ok, "Please confirm your account before logging in, you can resend the email here.")
    end

    it "keeps the typed address escaped in the link to resend the confirmation" do
      account = unconfirmed
      account.update_columns(email: "a\"<b>@example.test")
      site_sign_in(account.email)

      expect(alert.css("b")).to be_empty
      expect(alert.at_css("a")["href"]).to eq(resend_email_confirmation_path(email: account.email))
    end

    it "says a deactivated account is deactivated" do
      site_sign_in(deactivated.username)
      expect_refusal(:ok, "This account has been deactivated. Please contact #{support}.")
    end
  end

  describe "the English words on the wiki's sign-in page" do
    locked_text = "Your account has been locked due to too many failed login attempts. Use the unlock link in your " \
                  "email or contact an administrator at uottawa.makerepo@gmail.com to unlock your account"

    def expect_refusal(text)
      expect(response).to have_http_status(:ok)
      expect(alert_text).to eq(text)
    end

    it "says the same for a wrong password and for an unknown account" do
      wiki_sign_in(user.username, "wrong")
      expect_refusal("Invalid username/password")
      expect(user.reload.auth_attempts).to eq(1)

      wiki_sign_in("nobody-here")
      expect_refusal("Invalid username/password")
    end

    it "says how long a timed lock lasts" do
      wiki_sign_in(lock(5.minutes.from_now).username)
      expect_refusal("#{locked_text} or wait 5 minutes.")
    end

    it "names no wait for an admin lock" do
      wiki_sign_in(lock(nil).username)
      expect_refusal("#{locked_text}.")
    end

    it "asks an unconfirmed account to confirm" do
      wiki_sign_in(unconfirmed.username)
      expect_refusal("Please confirm your account before logging in. You can resend the confirmation email from " \
                     "the MakerRepo login page.")
    end

    it "says a deactivated account is deactivated" do
      wiki_sign_in(deactivated.username)
      expect_refusal("This account has been deactivated. Please contact #{support}.")
    end

    it "answers an unknown button with 'Invalid request'" do
      wiki_post(submit: "something")
      expect_refusal("Invalid request")
    end
  end

  describe "the French words on the site's sign-in page" do
    def refused_in_french(name, typed = password)
      site_sign_in(name, typed, params: { username_email: name, password: typed, locale: "fr" })
    end

    locked_text = "Votre compte a été verrouillé après un trop grand nombre de tentatives de connexion " \
                  "infructueuses. Utilisez le lien de déverrouillage reçu par courriel ou communiquez avec un " \
                  "administrateur pour déverrouiller votre compte"

    it "says the same for a wrong password and for an unknown account" do
      text = "Nom d'utilisateur, adresse courriel ou mot de passe incorrect."
      refused_in_french(user.username, "wrong")
      expect(response).to have_http_status(:unprocessable_content)
      expect(alert_text).to eq(text)
      expect(user.reload.auth_attempts).to eq(1)

      refused_in_french("nobody-here")
      expect(response).to have_http_status(:unprocessable_content)
      expect(alert_text).to eq(text)
    end

    it "says how long a timed lock lasts, with the link to write to an administrator" do
      refused_in_french(lock(1.hour.from_now).username)

      expect(response).to have_http_status(:unprocessable_content)
      expect(alert_text).to eq("#{locked_text} ou patientez environ une heure.")
      expect(alert.at_css("a.text-primary").to_h).to include("href" => "mailto:#{support}?subject=Account%20Locked")
    end

    it "names no wait for an admin lock" do
      refused_in_french(lock(nil).username)
      expect(alert_text).to eq("#{locked_text}.")
    end

    it "asks an unconfirmed account to confirm, with the link to resend to the typed address" do
      account = unconfirmed
      account.update_columns(email: "a\"<b>@example.test")
      refused_in_french(account.email)

      expect(response).to have_http_status(:ok)
      expect(alert_text).to eq("Veuillez confirmer votre compte avant de vous connecter. Vous pouvez renvoyer le " \
                               "courriel de confirmation ici.")
      expect(alert.css("b")).to be_empty
      expect(alert.at_css("a.text-primary").text).to eq("ici")
      expect(alert.at_css("a")["href"]).to eq(resend_email_confirmation_path(email: account.email))
    end

    it "says a deactivated account is deactivated" do
      refused_in_french(deactivated.username)
      expect(alert_text).to eq("Ce compte a été désactivé. Veuillez communiquer avec #{support}.")
    end
  end

  describe "the French words on the wiki's sign-in page" do
    def refused_in_french(name, typed = password) = wiki_sign_in(name, typed, locale: "fr")

    def expect_refusal(text)
      expect(response).to have_http_status(:ok)
      expect(alert_text).to eq(text)
    end

    locked_text = "Votre compte a été verrouillé après un trop grand nombre de tentatives de connexion " \
                  "infructueuses. Utilisez le lien de déverrouillage reçu par courriel ou communiquez avec un " \
                  "administrateur à l'adresse uottawa.makerepo@gmail.com pour déverrouiller votre compte"

    it "says the same for a wrong password and for an unknown account" do
      refused_in_french(user.username, "wrong")
      expect_refusal("Nom d'utilisateur, adresse courriel ou mot de passe incorrect.")
      expect(user.reload.auth_attempts).to eq(1)

      refused_in_french("nobody-here")
      expect_refusal("Nom d'utilisateur, adresse courriel ou mot de passe incorrect.")
    end

    it "says how long a timed lock lasts" do
      refused_in_french(lock(1.hour.from_now).username)
      expect_refusal("#{locked_text} ou patientez environ une heure.")
    end

    it "names no wait for an admin lock" do
      refused_in_french(lock(nil).username)
      expect_refusal("#{locked_text}.")
    end

    it "asks an unconfirmed account to confirm" do
      refused_in_french(unconfirmed.username)
      expect_refusal("Veuillez confirmer votre compte avant de vous connecter. Vous pouvez renvoyer le courriel " \
                     "de confirmation à partir de la page de connexion de MakerRepo.")
    end

    it "says a deactivated account is deactivated" do
      refused_in_french(deactivated.username)
      expect_refusal("Ce compte a été désactivé. Veuillez communiquer avec #{support}.")
    end

    it "answers an unknown button with a refusal" do
      wiki_post(submit: "something", locale: "fr")
      expect_refusal("Demande non valide")
    end
  end

  # The staff app signs in here; the answers are compared as bytes.
  describe "the JSON of the site's sign-in" do
    locked_start = "{\"error\":\"Your account has been locked due to too many failed login attempts. Use the unlock " \
                   "link in your email or contact an administrator at uottawa.makerepo@gmail.com to unlock your account"
    locked_end = ".\",\"support_email\":\"uottawa.makerepo@gmail.com\"}"

    def json_sign_in(name, locale, typed = password)
      site_sign_in(name, typed, params: { username_email: name, password: typed, locale: locale }.compact, as: :json)
    end

    def expect_bytes(status, body)
      expect(response).to have_http_status(status)
      expect(response.body).to eq(body)
    end

    [nil, "fr"].each do |locale|
      context "with #{locale || 'no'} locale asked for" do
        define_method(:sign_in_as_json) { |name, typed = password| json_sign_in(name, locale, typed) }

        it "refuses a wrong password and an unknown account in English" do
          body = "{\"error\":\"Incorrect username, email or password.\"}"
          sign_in_as_json(user.username, "wrong")
          expect_bytes(:unprocessable_content, body)
          sign_in_as_json("nobody-here")
          expect_bytes(:unprocessable_content, body)
        end

        it "refuses a locked account in English" do
          sign_in_as_json(lock(5.minutes.from_now).username)
          expect_bytes(:unprocessable_content, "#{locked_start} or wait 5 minutes#{locked_end}")
        end

        it "refuses an admin lock in English" do
          sign_in_as_json(lock(nil).username)
          expect_bytes(:unprocessable_content, "#{locked_start}#{locked_end}")
        end

        it "refuses an unconfirmed account in English" do
          sign_in_as_json(unconfirmed.username)
          expect_bytes(:unprocessable_content, "Account not confirmed")
        end

        it "answers a sign-in that works with the same three fields" do
          sign_in_as_json(user.username)
          expect_bytes(:ok, { user: user.reload.staff_app_session_json, signed_in: true, token: user.token }.to_json)
        end

        it "refuses too many tries in English" do
          allow(RateLimitCounter).to receive(:increment).and_return(SessionsController::SIGN_IN_RATE_LIMIT[:to] + 1)
          sign_in_as_json(user.username)
          expect_bytes(:too_many_requests, "{\"error\":\"Too many requests\"}")
        end
      end
    end

    # The length of the wait, and the answer to a deactivated account, have followed the request's language.
    it "words a long wait in the request's language inside the English sentence" do
      json_sign_in(lock(1.hour.from_now).username, "fr")
      expect_bytes(:unprocessable_content, "#{locked_start} or wait environ une heure#{locked_end}")
    end

    it "answers a deactivated account in the request's language" do
      name = deactivated.username
      json_sign_in(name, nil)
      expect_bytes(:unprocessable_content,
                   "{\"error\":\"This account has been deactivated. Please contact #{support}.\"," \
                   "\"support_email\":\"#{support}\"}")

      json_sign_in(name, "fr")
      expect_bytes(:unprocessable_content,
                   "{\"error\":\"Ce compte a été désactivé. Veuillez communiquer avec #{support}.\"," \
                   "\"support_email\":\"#{support}\"}")
    end
  end

  describe "the JSON of the API sign-in, with French asked for" do
    def api_sign_in(login, typed = password)
      post "/api/v1/session?locale=fr", params: { login: login, password: typed },
                                        headers: { "X-Request-Id" => "abcdefgh-1234" }, as: :json
    end

    def expect_error(status, code, message, extra = {})
      expect(response).to have_http_status(status)
      error = { code: code, message: message }.merge(extra, reference: "abcdefgh")
      expect(response.body).to eq({ error: error }.to_json)
    end

    it "refuses a wrong password in English" do
      api_sign_in(user.username, "wrong")
      expect_error(:unauthorized, "invalid_credentials", "Invalid login or password")
    end

    it "refuses a locked account in English" do
      api_sign_in(lock(1.hour.from_now).username)
      expect_error(:locked, "account_locked",
                   "Your account has been locked due to too many failed login attempts. Use the unlock link in your " \
                   "email or contact an administrator at #{support} to unlock your account or wait about 1 hour.",
                   { support_email: support })
    end

    it "names no wait for an admin lock" do
      api_sign_in(lock(nil).username)
      expect_error(:locked, "account_locked",
                   "Your account has been locked due to too many failed login attempts. Use the unlock link in your " \
                   "email or contact an administrator at #{support} to unlock your account.",
                   { support_email: support })
    end

    it "refuses an unconfirmed account in English" do
      api_sign_in(unconfirmed.username)
      expect_error(:forbidden, "account_unconfirmed", "Please confirm your account before logging in.")
    end

    it "refuses a deactivated account in English" do
      api_sign_in(deactivated.username)
      expect_error(:forbidden, "account_inactive", "This account has been deactivated. Please contact #{support}.",
                   { support_email: support })
    end
  end
end
