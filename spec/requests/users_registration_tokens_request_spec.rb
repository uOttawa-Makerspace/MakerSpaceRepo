# frozen_string_literal: true

require "rails_helper"

# Characterization spec for registration, email confirmation, password reset,
# email change and account-unlock tokens (UsersController, StaticPages
# forgot/reset, MsrMailer user emails). Chunk 9 "Identity".
#
# Tokens are ActiveSupport::MessageVerifier messages (`:user`, `:email`,
# `'unlock'`) with NO purpose and NO expiry baked in (except the reset flow's
# separately signed expiry timestamp). Emails are pinned by delivered outcome.
# Turnstile verification short-circuits to true in the test env
# (`TurnstileHelper#verify_turnstile`), so there is no captcha HTTP call.

RSpec.describe "User registration and tokens (HTTP contract)",
  type: :request,
  mutant_expression: ["UsersController*", "StaticPagesController*"] do
  include ActiveSupport::Testing::TimeHelpers

  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user) }
  let(:verifier) { Rails.application.message_verifier(:user) }

  before { block_external_http! }

  def deliveries
    ActionMailer::Base.deliveries
  end

  def login!(u, pw: password)
    post login_authentication_path, params: { username_email: u.username, password: pw }
  end

  def signed_in?
    get check_signed_in_path
    JSON.parse(response.body)["signed_in"] == "true"
  end

  def reset_params(u, pw: "NewPassw0rd!x#9", confirm: pw)
    {
      token: u.generate_token_for(:password_reset),
      password: pw,
      password_confirmation: confirm
    }
  end

  # What the password reset and unlock links say.
  let(:request_again_alert) { "This link has expired or has already been used. Please request a new one." }
  # What the email confirmation links say.
  let(:expired_alert) do
    "This link has expired or has already been used. If your email is already confirmed, just sign in. " \
      "Otherwise, request a new link."
  end

  # A fixed name: the password rules compare the password with the sign-up's words, so a random
  # name could make a sign-up fail at random.
  def registration_params(overrides = {})
    FactoryBot.attributes_for(:user, :regular_user, password: password, name: "Pat Member").merge(overrides)
  end

  describe "POST /new (registration)",
    mutant_expression: ["UsersController#create", "User#only_email_taken?", "User#email_held_by_any_account?"] do
    it "creates an unconfirmed user, emails a confirmation link, redirects with notice" do
      attrs = registration_params
      expect { perform_enqueued_jobs { post users_path, params: { user: attrs } } }.to change(User, :count).by(1)
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(
        "Account has been created, please look in your emails to confirm your email address."
      )
      created = User.find_by(username: attrs[:username])
      expect(created.confirmed).to be(false)
      expect(created.role).to eq("regular_user")
      expect(BCrypt::Password.new(created.password)).to eq(password)
      expect(deliveries.size).to eq(1)
      expect(deliveries.first.to).to eq([created.email])
      expect(deliveries.first.subject).to eq("Makerepo | Please confirm your email")
      expect(deliveries.first.body.to_s).to include("/confirm?token=")
    end

    it "json: success is answered with 201 and a message" do
      expect { post users_path, params: { user: registration_params }, as: :json }.to change(User, :count).by(1)
      expect(response).to have_http_status(:created)
      expect(JSON.parse(response.body)).to eq(
        "message" => "Account has been created, please look in your emails to confirm your email address."
      )
    end

    it "has the success message in French too" do
      I18n.with_locale(:fr) { expect(I18n.t("sessions.account_created")).to include("Votre compte a été créé") }
    end

    it "a username that is a route name is refused with a message and nothing is created" do
      expect {
        post users_path, params: { user: registration_params(username: "Admin") }
      }.not_to change(User, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(Nokogiri::HTML(response.body).at_css("#user_username_error").text).to eq("is reserved")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "invalid: re-renders new with 422 and persists nothing, sends no mail" do
      expect {
        post users_path, params: { user: registration_params(username: "bad name!") }
      }.not_to change(User, :count)
      expect(response).to have_http_status(:unprocessable_content)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "invalid json: returns the errors hash" do
      post users_path, params: { user: registration_params(email: "") }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)).to have_key("email")
    end

    it "rejects a weak password" do
      expect {
        post users_path, params: { user: registration_params(password: "abc") }
      }.not_to change(User, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "checks a bcrypt-shaped plaintext password for strength like any other (it is not skipped by its shape)" do
      shaped = "$2a$10$" + ("a" * 22) + "signupname" + ("b" * 21)
      expect {
        post users_path, params: { user: registration_params(username: "signupname", password: shaped) }
      }.not_to change(User, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end

    describe "when the email already belongs to an account" do
      let!(:existing) { create(:user, :regular_user) }
      let(:created_notice) { "Account has been created, please look in your emails to confirm your email address." }

      def sign_up_with(email, **overrides)
        perform_enqueued_jobs { post users_path, params: { user: registration_params(email: email, **overrides) } }
      end

      it "answers like a successful sign-up, creates nothing, and mails the existing address" do
        expect { sign_up_with(existing.email) }.not_to change(User, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq(created_notice)
        expect(deliveries.size).to eq(1)
        expect(deliveries.first.to).to eq([existing.email])
        expect(deliveries.first.subject).to include("Someone tried to sign up with your email")
        expect(deliveries.first.body.to_s).to include("/forgot_password")
      end

      it "matches the address regardless of case" do
        expect { sign_up_with(existing.email.upcase) }.not_to change(User, :count)
        expect(response).to redirect_to(root_path)
        expect(deliveries.map(&:to)).to eq([[existing.email]])
      end

      it "gives the same redirect and message as a new address" do
        sign_up_with(existing.email)
        taken = [response.status, response.location, flash[:notice]]
        sign_up_with("new.member@example.com")
        expect([response.status, response.location, flash[:notice]]).to eq(taken)
      end

      it "json: answers 201 with the same message" do
        expect { post users_path, params: { user: registration_params(email: existing.email) }, as: :json }
          .not_to change(User, :count)
        expect(response).to have_http_status(:created)
        expect(JSON.parse(response.body)).to eq("message" => created_notice)
      end

      it "sends at most three notices an hour to one address, answering the same each time",
         mutant_expression: ["UsersController#create", "SessionsController#mail_budget_left?"] do
        5.times do
          sign_up_with(existing.email)
          expect(response).to redirect_to(root_path)
          expect(flash[:notice]).to eq(created_notice)
        end
        expect(deliveries.size).to eq(3)
      end

      it "hashes the password once whether the address is free or taken" do
        allow(BCrypt::Password).to receive(:create).and_call_original
        sign_up_with("new.member@example.com")
        expect(BCrypt::Password).to have_received(:create).once

        RSpec::Mocks.space.proxy_for(BCrypt::Password).reset
        allow(BCrypt::Password).to receive(:create).and_call_original
        sign_up_with(existing.email)
        expect(BCrypt::Password).to have_received(:create).once
      end

      it "answers an address held by a deleted account the same way, without mailing it or failing" do
        deleted = create(:user, :regular_user)
        deleted.update_columns(deleted: true)
        expect { sign_up_with(deleted.email) }.not_to change { User.unscoped.count }
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq(created_notice)
        perform_enqueued_jobs
        expect(deliveries).to be_empty
      end

      it "answers the loser of two simultaneous sign-ups like a normal sign-up" do
        email = "new.member@example.com"
        raced = false
        allow_any_instance_of(User).to receive(:save).and_wrap_original do |original, *args|
          unless raced
            raced = true
            create(:user, :regular_user, email: email)
          end
          original.call(*args, **{ validate: false })
        end
        sign_up_with(email)
        expect(User.where(email: email).count).to eq(1)
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq(created_notice)
      end

      it "answers an address taken after the first check like a normal sign-up" do
        email = "new.member@example.com"
        raced = false
        allow_any_instance_of(User).to receive(:save).and_wrap_original do |original, *args|
          unless raced
            raced = true
            create(:user, :regular_user, email: email)
          end
          original.call(*args)
        end
        sign_up_with(email)
        expect(User.where(email: email).count).to eq(1)
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq(created_notice)
      end

      # The password rules compare the password with words of the email, so the emails here are
      # fixed: one pair the rules accept and one pair they refuse with the same reason.
      it "gives a real sign-up and a taken-email attempt the same HTML and JSON responses" do
        sign_up_with("first.free@example.com")
        html_real = [response.status, response.location, flash[:notice], flash[:alert]]
        sign_up_with(existing.email)
        expect([response.status, response.location, flash[:notice], flash[:alert]]).to eq(html_real)

        post users_path, params: { user: registration_params(email: "second.free@example.com") }, as: :json
        json_real = [response.status, response.body]
        post users_path, params: { user: registration_params(email: existing.email) }, as: :json
        expect([response.status, response.body]).to eq(json_real)
      end

      it "refuses a taken-email attempt for the same password reason as a real sign-up" do
        create(:user, :regular_user, email: "asa.taken@example.com")
        expect { sign_up_with("asa.free@example.com") }.not_to change(User, :count)
        html_real = [response.status, response.body.include?("is too similar to your email")]
        sign_up_with("asa.taken@example.com")
        expect([response.status, response.body.include?("is too similar to your email")]).to eq(html_real)
        expect(html_real).to eq([422, true])
        expect(response.body).not_to include(I18n.t("activerecord.errors.models.user.attributes.email.taken"))

        post users_path, params: { user: registration_params(email: "asa.free@example.com") }, as: :json
        json_real = [response.status, response.body]
        post users_path, params: { user: registration_params(email: "asa.taken@example.com") }, as: :json
        expect([response.status, response.body]).to eq(json_real)
        expect(JSON.parse(response.body)).to eq("password" => ["is too similar to your email"])
        perform_enqueued_jobs
        expect(deliveries).to be_empty
      end

      it "shows other errors but never that the email is taken" do
        expect { sign_up_with(existing.email, username: "bad name!") }.not_to change(User, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).not_to include(I18n.t("activerecord.errors.models.user.attributes.email.taken"))
        perform_enqueued_jobs
        expect(deliveries).to be_empty
      end

      it "json: other errors do not list the email" do
        post users_path, params: { user: registration_params(email: existing.email, username: "bad name!") }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)).not_to have_key("email")
      end
    end

    it "requires the waiver" do
      expect {
        post users_path, params: { user: registration_params(read_and_accepted_waiver_form: false) }
      }.not_to change(User, :count)
    end

    it "ignores a mass-assigned role (not permitted)" do
      attrs = registration_params.merge(role: "admin", confirmed: true)
      post users_path, params: { user: attrs }
      created = User.find_by(username: attrs[:username])
      expect(created.role).to eq("regular_user")
      expect(created.confirmed).to be(false)
    end

    it "stores a valid avatar" do
      attrs = registration_params.merge(avatar: AvatarTestHelper.png)
      post users_path, params: { user: attrs }
      expect(User.find_by(username: attrs[:username]).avatar).to be_attached
    end

    it "rejects a non-image avatar" do
      attrs = registration_params.merge(avatar: AvatarTestHelper.stl)
      expect { post users_path, params: { user: attrs } }.not_to change(User, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "sends a signed-in user home and creates no account" do
      login!(user)
      expect { post users_path, params: { user: registration_params } }.not_to change(User, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You are already signed in.")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "answers a signed-in json registration with 403 and creates no account" do
      login!(user)
      expect { post users_path, params: { user: registration_params }, as: :json }.not_to change(User, :count)
      expect(response).to have_http_status(:forbidden)
      expect(JSON.parse(response.body)["error"]).to eq("You are already signed in.")
    end

    it "words the refusal in French when the locale is French" do
      login!(user)
      I18n.with_locale(:fr) { expect(I18n.t("sessions.already_signed_in")).to eq("Vous êtes déjà connecté.") }
    end

    it "works for a guest (no session)" do
      post users_path, params: { user: registration_params }
      expect(response).to redirect_to(root_path)
    end
  end

  describe "GET /new", mutant_expression: "UsersController#new" do
    it "renders for guests" do
      get new_user_path
      expect(response).to have_http_status(:ok)
    end

    it "redirects signed-in users" do
      login!(user)
      get new_user_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You are already signed in.")
    end
  end

  describe "POST /resend_confirmation",
    mutant_expression: ["UsersController#send_confirmation", "SessionsController#mail_budget_left?"] do
    let(:notice) { "If that email belongs to an account that still needs confirming, a confirmation email has been sent." }

    it "emails a fresh confirmation link to a known address" do
      u = create(:user, :regular_user_not_confirmed)
      perform_enqueued_jobs { post resend_confirmation_users_path, params: { user: { email: u.email } } }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(notice)
      expect(deliveries.size).to eq(1)
      expect(deliveries.first.to).to eq([u.email])
      expect(deliveries.first.subject).to eq("Makerepo | Please confirm your email")
    end

    it "answers the same for an unknown email and sends nothing" do
      post resend_confirmation_users_path, params: { user: { email: "nobody@example.com" } }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(notice)
      expect(flash[:alert]).to be_nil
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "does not mail an account that is already confirmed, and answers the same" do
      u = create(:user, :regular_user)
      perform_enqueued_jobs { post resend_confirmation_users_path, params: { user: { email: u.email } } }
      expect(flash[:notice]).to eq(notice)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "redirects back to the referer when present" do
      post resend_confirmation_users_path,
          params: { user: { email: "nobody@example.com" } },
          headers: { "HTTP_REFERER" => "http://www.example.com/login" }
      expect(response).to redirect_to("http://www.example.com/login")
    end

    it "does not send for soft-deleted users" do
      u = create(:user, :regular_user_not_confirmed, deleted: true)
      perform_enqueued_jobs { post resend_confirmation_users_path, params: { user: { email: u.email } } }
      expect(flash[:notice]).to eq(notice)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "gives the same answer when the user param is missing or not a hash" do
      post resend_confirmation_users_path
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(notice)
      post resend_confirmation_users_path, params: { user: "nobody@example.com" }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(notice)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "answers the same for a very long email value" do
      post resend_confirmation_users_path, params: { user: { email: "a" * 3000 } }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(notice)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    # test env uses :null_store (never counts), so back the limiter's store with a counter
    context "rate limited" do
      before do
        counts = Hash.new(0)
        allow(RateLimitCounter).to receive(:increment) { |key, *| counts[key] += 1 }
      end

      it "mails an address at most 3 times an hour and answers the same once limited" do
        u = create(:user, :regular_user_not_confirmed)
        4.times do
          perform_enqueued_jobs { post resend_confirmation_users_path, params: { user: { email: u.email } } }
          expect(response).to redirect_to(root_path)
          expect(flash[:notice]).to eq(notice)
        end
        expect(deliveries.size).to eq(3)
      end

      it "does not count unknown or confirmed addresses against a real account's budget" do
        confirmed = create(:user, :regular_user)
        5.times { post resend_confirmation_users_path, params: { user: { email: confirmed.email } } }
        5.times { post resend_confirmation_users_path, params: { user: { email: "nobody@example.test" } } }
        u = create(:user, :regular_user_not_confirmed)
        perform_enqueued_jobs { post resend_confirmation_users_path, params: { user: { email: u.email } } }
        expect(deliveries.size).to eq(1)
      end

      it "allows 30 requests an hour per client IP, then mails nothing and answers the same" do
        29.times { |i| post resend_confirmation_users_path, params: { user: { email: "n#{i}@example.test" } } }
        u = create(:user, :regular_user_not_confirmed)
        perform_enqueued_jobs { post resend_confirmation_users_path, params: { user: { email: u.email } } }
        expect(deliveries.size).to eq(1)
        perform_enqueued_jobs { post resend_confirmation_users_path, params: { user: { email: u.email } } }
        expect(flash[:notice]).to eq(notice)
        expect(deliveries.size).to eq(1)
      end
    end
  end

  describe "POST /confirm",
    mutant_expression: ["UsersController#apply_confirmation", "User#confirm_email!"] do
    let(:unconfirmed) { create(:user, :regular_user_not_confirmed) }
    let(:confirm_token) { unconfirmed.generate_token_for(:email_confirmation) }

    it "confirms the account and sends the welcome email", :perform_jobs do
      post confirm_users_path, params: { token: confirm_token }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(
        "The email has been confirmed, you can now fully use your Makerepo Account !"
      )
      expect(unconfirmed.reload.confirmed).to be(true)
      expect(deliveries.size).to eq(1)
      expect(deliveries.first.to).to eq([unconfirmed.email])
      expect(deliveries.first.subject).to eq("Welcome to MakerRepo")
    end

    it "the token expires after 3 days" do
      # confirmation tokens are purpose-scoped and expire (3 days)
      token = confirm_token
      travel 73.hours do
        post confirm_users_path, params: { token: token }
        expect(flash[:alert]).to eq(expired_alert)
        expect(unconfirmed.reload.confirmed).to be(false)
      end
    end

    # A second click: both requests found the account before either confirmed it.
    it "says the address is confirmed and mails nobody when another request confirmed it first", :perform_jobs do
      token = confirm_token
      allow(User).to receive(:find_by_token_for).and_wrap_original do |original, *args|
        original.call(*args).tap { |found| User.where(id: found.id).update_all(confirmed: true) }
      end
      post confirm_users_path, params: { token: token }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("The email has been confirmed, you can now fully use your Makerepo Account !")
      expect(deliveries).to be_empty
    end

    it "still works just inside 3 days" do
      token = confirm_token
      travel 71.hours do
        post confirm_users_path, params: { token: token }
        expect(unconfirmed.reload.confirmed).to be(true)
      end
    end

    it "cannot be replayed: the second use is refused and sends no second welcome email", :perform_jobs do
      # the token is bound to the confirmed flag
      token = confirm_token
      2.times { post confirm_users_path, params: { token: token } }
      expect(deliveries.map(&:subject)).to eq(["Welcome to MakerRepo"])
      expect(flash[:alert]).to eq(expired_alert)
    end

    it "a legacy token (plain :user verifier message, mailed before the deploy) is refused with the expired message" do
      post confirm_users_path, params: { token: verifier.generate(unconfirmed.id) }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(expired_alert)
      expect(unconfirmed.reload.confirmed).to be(false)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "tampered token: alert, nothing changes" do
      post confirm_users_path, params: { token: confirm_token + "x" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(expired_alert)
      expect(unconfirmed.reload.confirmed).to be(false)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "missing token: same alert" do
      post confirm_users_path
      expect(flash[:alert]).to eq(expired_alert)
    end

    it "another purpose's token (password reset) does not confirm" do
      post confirm_users_path, params: { token: unconfirmed.generate_token_for(:password_reset) }
      expect(flash[:alert]).to eq(expired_alert)
      expect(unconfirmed.reload.confirmed).to be(false)
    end

    it "a soft-deleted user's token is refused" do
      u = create(:user, :regular_user_not_confirmed)
      tok = u.generate_token_for(:email_confirmation)
      u.update_columns(deleted: true)
      post confirm_users_path, params: { token: tok }
      expect(flash[:alert]).to eq(expired_alert)
      expect(User.unscoped.find(u.id).confirmed).to be(false)
    end

    it "queues the confirmation mail instead of sending it inline" do
      expect { post users_path, params: { user: registration_params } }
        .to have_enqueued_mail(MsrMailer, :confirmation_email)
      expect(deliveries).to be_empty
    end

    it "refuses a sign-up from an IP that has tried 30 times in an hour, html and json" do
      30.times { post users_path, params: { user: { username: "x" } } }
      expect { post users_path, params: { user: registration_params } }.not_to change(User, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Too many sign-up attempts, please try again later.")
      post users_path, params: { user: registration_params }, as: :json
      expect(response).to have_http_status(:too_many_requests)
    end

    it "the emailed link from registration confirms the account" do
      attrs = registration_params
      perform_enqueued_jobs { post users_path, params: { user: attrs } }
      token = CGI.unescape(deliveries.first.body.to_s[/confirm\?token=([^"'&\s<]+)/, 1])
      post confirm_users_path, params: { token: token }
      expect(User.find_by(username: attrs[:username]).confirmed).to be(true)
    end
  end

  describe "an email confirmation link opened again", mutant_expression: "UsersController#email_link_expired_alert" do
    let(:english) do
      "This link has expired or has already been used. If your email is already confirmed, just sign in. " \
        "Otherwise, request a new link."
    end
    let(:french) do
      "Ce lien a expiré ou a déjà été utilisé. Si votre courriel est déjà confirmé, connectez-vous. " \
        "Sinon, demandez un nouveau lien."
    end
    let(:used) do
      user = create(:user, :regular_user_not_confirmed)
      user.generate_token_for(:email_confirmation).tap { user.confirm_email! }
    end

    { "en" => :english, "fr" => :french }.each do |locale, text|
      it "answers a used link and a made-up one the same, in the page's language (#{locale})" do
        [used, "made-up"].each do |token|
          get confirm_users_path(token:, locale:)
          expect(flash[:alert]).to eq(send(text))

          post confirm_users_path(locale:), params: { token: }
          expect(flash[:alert]).to eq(send(text))
        end
      end

      it "tells a signed-in member the same about a change of address (#{locale})" do
        session_login!(create(:user, :regular_user))

        get confirm_edited_email_users_path(token: "made-up", locale:)
        expect(flash[:alert]).to eq(send(text))

        post confirm_edited_email_users_path(locale:), params: { token: "made-up" }
        expect(flash[:alert]).to eq(send(text))
      end
    end

    it "keeps the unlock link's and the reset link's text" do
      get unlock_account_users_path(token: "made-up")
      expect(flash[:alert]).to eq("This link has expired or has already been used. Please request a new one.")

      get reset_password_form_users_path(token: "made-up")
      expect(flash[:alert]).to eq("This link has expired or has already been used. Please request a new one.")
    end
  end

  describe "password reset request (StaticPages#reset_password)",
    mutant_expression: ["StaticPagesController#forgot_password", "StaticPagesController#reset_password",
                        "SessionsController#mail_budget_left?"] do
    it "GET /forgot_password renders" do
      get forgot_password_path
      expect(response).to have_http_status(:ok)
    end

    it "emails a reset link to a known address and answers uniformly" do
      perform_enqueued_jobs { patch reset_password_path, params: { email: " #{user.email.upcase} " } }
      expect(response).to have_http_status(:ok)
      expect(flash[:notice]).to eq("A reset link email has been sent to the email if the account exists.")
      expect(deliveries.size).to eq(1)
      expect(deliveries.first.to).to eq([user.email])
      expect(deliveries.first.subject).to eq("Reset your MakerRepo password")
      expect(deliveries.first.body.to_s).to include("reset_password_form?token=")
    end

    it "unknown address: same notice, no mail" do
      patch reset_password_path, params: { email: "nobody@example.com" }
      expect(flash[:notice]).to eq("A reset link email has been sent to the email if the account exists.")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "blank address: alert, no mail" do
      patch reset_password_path, params: { email: "" }
      expect(response).to have_http_status(:ok)
      expect(flash.now[:alert]).to eq("Please enter an email address.")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "queues the mail instead of sending it inline" do
      expect { patch reset_password_path, params: { email: user.email } }
        .to have_enqueued_mail(MsrMailer, :forgot_password)
      expect(deliveries).to be_empty
    end

    it "mails an address at most 3 times an hour, with the same answer each time" do
      4.times do
        patch reset_password_path, params: { email: user.email }
        expect(flash[:notice]).to eq("A reset link email has been sent to the email if the account exists.")
      end
      expect(enqueued_jobs.count { |j| j["job_class"] == ApplicationMailer.delivery_job.name }).to eq(3)
    end

    it "does not count unknown addresses against anyone's budget and answers the same" do
      5.times { patch reset_password_path, params: { email: "nobody@example.com" } }
      perform_enqueued_jobs { patch reset_password_path, params: { email: user.email } }
      expect(deliveries.size).to eq(1)
    end

    it "answers the same when one IP asks too often" do
      30.times { |i| patch reset_password_path, params: { email: "nobody#{i}@example.com" } }
      patch reset_password_path, params: { email: user.email }
      expect(response).to have_http_status(:ok)
      expect(flash[:notice]).to eq("A reset link email has been sent to the email if the account exists.")
      expect(enqueued_jobs).to be_empty
    end

    it "soft-deleted user gets no email" do
      u = create(:user, :regular_user, deleted: true)
      patch reset_password_path, params: { email: u.email }
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "sends to locked and inactive accounts too" do
      u = create(:user, :regular_user, deactivated_at: Time.current, locked: true)
      perform_enqueued_jobs { patch reset_password_path, params: { email: u.email } }
      expect(deliveries.size).to eq(1)
    end
  end

  describe "password reset (GET /reset_password_form, PATCH /reset_password_confirmation)",
    mutant_expression: ["UsersController#reset_password_form", "UsersController#reset_password_confirmation",
                        "User#store_new_password!"] do
    it "renders the form with the token as a hidden field" do
      token = user.generate_token_for(:password_reset)
      get reset_password_form_users_path, params: { token: token }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('name="token"').and include(token)
    end

    it "a garbage, missing or legacy-format link redirects to the forgot-password page with the expired message" do
      # the form validates the token on GET; previously mailed links (user_token + expiry_date_token) are dead
      [{ token: "garbage" }, {}, { user_token: verifier.generate(user.id), expiry_date_token: verifier.generate(1.day.from_now) }].each do |params|
        get reset_password_form_users_path, params: params
        expect(response).to redirect_to(forgot_password_path)
        expect(flash[:alert]).to eq(request_again_alert)
      end
    end

    it "full flow: emailed link resets the password, confirms by email, and the new password works", :perform_jobs do
      perform_enqueued_jobs { patch reset_password_path, params: { email: user.email } }
      link = deliveries.first.body.to_s[/reset_password_form\?[^"'\s<]+/]
      query = Rack::Utils.parse_query(CGI.unescapeHTML(link.split("?", 2).last))
      deliveries.clear

      patch reset_password_confirmation_users_path,
            params: { token: query["token"],
                      password: "NewPassw0rd!x#9", password_confirmation: "NewPassw0rd!x#9" }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("Your password has been updated, an email will be sent to confirm!")
      expect(deliveries.size).to eq(1)
      expect(deliveries.first.to).to eq([user.email])
      expect(deliveries.first.subject).to eq("MakerRepo | Your password has been changed")

      login!(user, pw: "NewPassw0rd!x#9")
      expect(response).to redirect_to(root_path)
    end

    it "the old password stops working" do
      patch reset_password_confirmation_users_path, params: reset_params(user)
      login!(user)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "mismatched confirmation: alert, password unchanged" do
      patch reset_password_confirmation_users_path,
            params: reset_params(user, confirm: "different")
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Your password and password confirmation do not match.")
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "a link older than 2 hours is expired: alert, password unchanged" do
      # reset tokens expire after 2 hours (was a separate 24h timestamp)
      params = reset_params(user)
      travel 121.minutes do
        patch reset_password_confirmation_users_path, params: params
        expect(flash[:alert]).to eq(request_again_alert)
      end
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "a link younger than 2 hours still works" do
      params = reset_params(user)
      travel 119.minutes do
        patch reset_password_confirmation_users_path, params: params
        expect(flash[:notice]).to start_with("Your password has been updated")
      end
    end

    it "tampered token: expired alert, password unchanged" do
      p = reset_params(user)
      patch reset_password_confirmation_users_path, params: p.merge(token: p[:token] + "x")
      expect(flash[:alert]).to eq(request_again_alert)
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "the same link cannot be reused after a successful reset" do
      # the token is bound to the password digest, so it dies once the password changes
      p = reset_params(user)
      patch reset_password_confirmation_users_path, params: p
      expect(flash[:notice]).to start_with("Your password has been updated")
      patch reset_password_confirmation_users_path,
            params: p.merge(password: "SecondPassw0rd!x#7", password_confirmation: "SecondPassw0rd!x#7")
      expect(flash[:alert]).to eq(request_again_alert)
      expect(user.reload.authenticate_password("NewPassw0rd!x#9")).to be(true)
    end

    it "allows 30 attempts an hour from one IP" do
      29.times { patch reset_password_confirmation_users_path, params: { token: "garbage" } }
      patch reset_password_confirmation_users_path, params: reset_params(user)
      expect(flash[:notice]).to start_with("Your password has been updated")
      expect(user.reload.authenticate_password("NewPassw0rd!x#9")).to be(true)
    end

    it "answers further attempts from that IP like a throttled reset request, and changes nothing" do
      30.times { patch reset_password_path, params: { email: "nobody@example.com" } }
      patch reset_password_path, params: { email: user.email }
      throttled_reset = { status: response.status, notice: flash[:notice] }
      expect(throttled_reset).to eq(status: 200, notice: "A reset link email has been sent to the email if the account exists.")

      30.times { patch reset_password_confirmation_users_path, params: { token: "garbage" } }
      perform_enqueued_jobs { patch reset_password_confirmation_users_path, params: reset_params(user) }

      expect(status: response.status, notice: flash[:notice]).to eq(throttled_reset)
      expect(response.body).to include(I18n.t("static_pages.forgot_password.title"))
        .and include(%(action="#{reset_password_path}"))
      expect(user.reload.authenticate_password(password)).to be(true)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "a mismatched confirmation does not consume the link" do
      p = reset_params(user)
      patch reset_password_confirmation_users_path, params: p.merge(password_confirmation: "different")
      patch reset_password_confirmation_users_path, params: p
      expect(flash[:notice]).to start_with("Your password has been updated")
    end

    it "an old confirmation-email token (same :user verifier, no purpose) cannot reset a password" do
      # reset tokens are purpose-scoped and bound to the user; a confirmation token plus any timestamp no longer works
      patch reset_password_confirmation_users_path,
            params: { token: verifier.generate(user.id), user_token: verifier.generate(user.id),
                      expiry_date_token: verifier.generate(1.day.from_now),
                      password: "NewPassw0rd!x#9", password_confirmation: "NewPassw0rd!x#9" }
      expect(flash[:alert]).to eq(request_again_alert)
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "another user's reset token cannot reset this account" do
      other = create(:user, :regular_user)
      patch reset_password_confirmation_users_path, params: reset_params(other)
      expect(user.reload.authenticate_password(password)).to be(true)
      expect(other.reload.authenticate_password(password)).to be(false)
    end

    it "a reset revokes JWTs issued before it" do
      tok = user.token
      patch reset_password_confirmation_users_path, params: reset_params(user)
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{tok}" }
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end

    it "a reset also clears a timed (brute-force) lockout, current or lapsed" do
      [4.minutes.from_now, 1.minute.ago].each do |until_time|
        user.update_columns(locked: true, locked_until: until_time, auth_attempts: 5)
        patch reset_password_confirmation_users_path, params: reset_params(user)
        user.reload
        expect(user.locked).to be(false)
        expect(user.auth_attempts).to eq(0)
        expect(user.locked_until).to be_nil
      end
    end

    it "works for a legacy user whose row fails an unrelated validation" do
      # only the password columns are written
      user.update_columns(username: "old_user_name_longer_than_20", gender: "stale value")
      expect(user.reload).not_to be_valid
      patch reset_password_confirmation_users_path, params: reset_params(user)
      expect(flash[:notice]).to start_with("Your password has been updated")
      expect(user.reload.authenticate_password("NewPassw0rd!x#9")).to be(true)
      expect(user.token_version).to eq(1)
    end

    it "a database error while storing the password is reported, shown as a failed change, and sends no mail" do
      allow_any_instance_of(User).to receive(:bump_token_version!).and_raise(ActiveRecord::StatementInvalid, "boom")
      expect(Rails.error).to receive(:report).with(an_instance_of(ActiveRecord::StatementInvalid), hash_including(handled: true))
      patch reset_password_confirmation_users_path, params: reset_params(user)
      expect(flash[:alert]).to start_with("Your new password could not be saved because of a problem on our side.")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "a concurrent bump during the reset is an expected race: not reported, told to use the link again, link stays valid" do
      allow_any_instance_of(User).to receive(:store_new_password!).and_wrap_original do |m, *args, **opts|
        User.where(id: m.receiver.id).update_all("token_version = token_version + 1")
        m.call(*args, **opts)
      end
      expect(Rails.error).not_to receive(:report)
      params = reset_params(user)
      patch reset_password_confirmation_users_path, params: params
      expect(response).to redirect_to(reset_password_form_users_path(token: params[:token]))
      expect(flash[:alert]).to eq("Your account changed while resetting the password. Please use the link again.")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
      allow_any_instance_of(User).to receive(:store_new_password!).and_call_original
      patch reset_password_confirmation_users_path, params: params
      expect(flash[:notice]).to start_with("Your password has been updated")
    end

    it "a double submit gets the neutral invalid-link message (the link no longer resolves), not 'use the link again'" do
      params = reset_params(user)
      allow_any_instance_of(User).to receive(:store_new_password!).and_wrap_original do |m, *args, **opts|
        # the first submit commits between this request's token lookup and its write
        User.where(id: m.receiver.id).update_all(
          ["password = ?, token_version = token_version + 1", BCrypt::Password.create("Other-passw0rd#y", cost: 4).to_s]
        )
        m.call(*args, **opts)
      end
      patch reset_password_confirmation_users_path, params: params
      expect(response).to redirect_to(login_path)
      expect(flash[:alert]).to eq("Your reset link is no longer valid. Please sign in or request a new link.")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "a link that stops resolving because the account was soft-deleted gets the same neutral message (no account state revealed)" do
      params = reset_params(user)
      allow_any_instance_of(User).to receive(:store_new_password!).and_wrap_original do |m, *args, **opts|
        User.unscoped.where(id: m.receiver.id).update_all("deleted = true, token_version = token_version + 1")
        m.call(*args, **opts)
      end
      patch reset_password_confirmation_users_path, params: params
      expect(response).to redirect_to(login_path)
      expect(flash[:alert]).to eq("Your reset link is no longer valid. Please sign in or request a new link.")
    end

    it "a reset does not lift an admin lock: the new password is saved and the login is still refused" do
      # only the timed brute-force lockout is cleared by a reset
      user.update_columns(locked: true, locked_until: 99.years.from_now, auth_attempts: 5)
      patch reset_password_confirmation_users_path, params: reset_params(user)
      expect(flash[:notice]).to start_with("Your password has been updated")
      user.reload
      expect(user.authenticate_password("NewPassw0rd!x#9")).to be(true)
      expect(user.locked).to be(true)
      expect(user.locked_until).to be > 90.years.from_now
      post login_authentication_path, params: { username_email: user.username, password: "NewPassw0rd!x#9" }
      expect(flash[:alert]).to include("locked")
      expect(session[:user_id]).not_to eq(user.id)
      user.update_columns(locked_until: nil)
      patch reset_password_confirmation_users_path, params: reset_params(user, pw: "AnotherPassw0rd!y#7")
      expect(user.reload.locked).to be(true)
    end

    it "a reset does not confirm an unconfirmed account" do
      u = create(:user, :regular_user_not_confirmed)
      patch reset_password_confirmation_users_path, params: reset_params(u)
      expect(u.reload.confirmed).to be(false)
    end

    it "does not sign the user in" do
      patch reset_password_confirmation_users_path, params: reset_params(user)
      expect(signed_in?).to be(false)
    end

    it "refuses a weak new password and leaves the link usable" do
      # the strength rules run on the plain password
      p = reset_params(user, pw: "abc")
      patch reset_password_confirmation_users_path, params: p
      expect(response).to redirect_to(reset_password_form_users_path(token: p[:token]))
      expect(flash[:alert]).to start_with("Your password was not changed:")
      expect(user.reload.authenticate_password(password)).to be(true)
      patch reset_password_confirmation_users_path, params: reset_params(user)
      expect(flash[:notice]).to start_with("Your password has been updated")
    end

    it "succeeds even when the bcrypt hash happens to contain the username (strength rules are not re-run on the hash)" do
      # the hashing save re-ran the nobspw validator on the hash and raised (save!) for such a hash
      u = create(:user, :regular_user, username: "hunterxsmith")
      forced = "$2a$12$" + ("a" * 22) + "hunterxsmith" + ("b" * 19)
      allow(BCrypt::Password).to receive(:create).and_return(BCrypt::Password.new(forced))
      patch reset_password_confirmation_users_path, params: reset_params(u)
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to start_with("Your password has been updated")
      expect(u.reload.password).to eq(forced)
    end

    it "checks the link first, then the confirmation, then the strength" do
      p = reset_params(user, pw: "abc", confirm: "abd")
      patch reset_password_confirmation_users_path, params: p.merge(token: "garbage")
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(request_again_alert)
      patch reset_password_confirmation_users_path, params: p
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Your password and password confirmation do not match.")
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "names every strength problem in the alert and sends no mail" do
      p = reset_params(user, pw: "abc")
      perform_enqueued_jobs { patch reset_password_confirmation_users_path, params: p }
      expect(response).to have_http_status(:found)
      expect(response).to redirect_to(reset_password_form_users_path(token: p[:token]))
      expect(flash[:alert]).to eq(
        "Your password was not changed: Password is too short. " \
        "Password does not have enough unique characters. Password is too common."
      )
      perform_enqueued_jobs
      expect(deliveries).to be_empty
      expect(user.reload.token_version).to eq(0)
    end

    it "a blank new password is refused as a strength problem and leaves the link usable" do
      p = reset_params(user, pw: "")
      patch reset_password_confirmation_users_path, params: p
      expect(response).to redirect_to(reset_password_form_users_path(token: p[:token]))
      expect(flash[:alert]).to eq("Your password was not changed: Password This field is required.")
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "gives the blank-password alert in French, ending with one full stop" do
      p = reset_params(user, pw: "")
      patch reset_password_confirmation_users_path(locale: "fr"), params: p
      expect(flash[:alert]).to eq("Votre mot de passe n'a pas été modifié : Mot de passe Ce champ est requis.")
    end

    it "an expired or used link sends no mail and keeps the password" do
      p = reset_params(user)
      travel 121.minutes do
        perform_enqueued_jobs { patch reset_password_confirmation_users_path, params: p }
      end
      expect(response).to redirect_to(root_path)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "a success mails the owner once and bumps the token version" do
      perform_enqueued_jobs { patch reset_password_confirmation_users_path, params: reset_params(user) }
      expect(response).to have_http_status(:found)
      expect(response).to redirect_to(root_path)
      expect(deliveries.map(&:to)).to eq([[user.email]])
      expect(user.reload.token_version).to eq(1)
    end

    it "a member signed in as another account who resets this one stays signed in, their session version untouched" do
      other = create(:user, :regular_user)
      login!(other)
      before_version = session[:token_version]
      patch reset_password_confirmation_users_path, params: reset_params(user)
      expect(flash[:notice]).to start_with("Your password has been updated")
      expect(session[:user_id]).to eq(other.id)
      expect(session[:token_version]).to eq(before_version)
      expect(user.reload.authenticate_password("NewPassw0rd!x#9")).to be(true)
      expect(signed_in?).to be(true)
    end

    it "a signed-in owner who resets their own password keeps the new token version in the session" do
      login!(user)
      patch reset_password_confirmation_users_path, params: reset_params(user)
      expect(session[:user_id]).to eq(user.id)
      expect(session[:token_version]).to eq(1)
    end

    it "soft-deleted user: the link is treated as expired" do
      u = create(:user, :regular_user)
      p = reset_params(u)
      u.update_columns(deleted: true)
      patch reset_password_confirmation_users_path, params: p
      expect(flash[:alert]).to eq(request_again_alert)
    end
  end

  # The email change: POST /change_email needs the current password; the emailed link only shows a
  # confirmation page (GET) that does nothing until the signed-in owner of the
  # token submits it (POST); the token dies once the address changes.
  describe "email change (POST /change_email, GET+POST /confirm_edited_email)",
    mutant_expression: [
      "UsersController#change_email",
      "UsersController#confirm_edited_email",
      "UsersController#apply_edited_email",
    ] do
    let(:new_email) { "brand.new@example.com" }
    let(:change_params) { { new_email: new_email, confirm_new_email: new_email, current_password: password } }

    def confirm_form_token
      Nokogiri::HTML(response.body).at_css("form[action='/confirm_edited_email'] input[name='token']")&.[]("value")
    end

    it "a cross-site GET to /change_email does nothing: no token is mailed (it falls through to the profile catch-all, a 404)" do
      login!(user)
      get "/change_email", params: { new_email: new_email, confirm_new_email: new_email }
      expect(response).to have_http_status(:not_found)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
      expect(user.reload.email).not_to eq(new_email)
    end

    it "guest is redirected to login" do
      post change_email_users_path, params: change_params
      expect(response.location).to start_with("http://www.example.com/login")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "sends a confirmation to the NEW address when the current password is right", :perform_jobs do
      login!(user)
      post change_email_users_path, params: change_params
      expect(response).to redirect_to(settings_admin_path)
      expect(flash[:notice]).to eq("A confirmation email has been sent to the new email")
      expect(deliveries.size).to eq(1)
      expect(deliveries.first.to).to eq([new_email])
      expect(deliveries.first.subject).to eq("Makerepo | Please confirm your new email")
      expect(user.reload.email).not_to eq(new_email)
    end

    it "is refused without the current password" do
      login!(user)
      post change_email_users_path, params: change_params.except(:current_password)
      expect(response).to redirect_to(settings_admin_path)
      expect(flash[:alert]).to eq("Please enter your current password.")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "is refused with a wrong current password" do
      login!(user)
      post change_email_users_path, params: change_params.merge(current_password: "Wrong-passw0rd#")
      expect(response).to redirect_to(settings_admin_path)
      expect(flash[:alert]).to eq("Incorrect current password.")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "mismatch" do
      login!(user)
      post change_email_users_path, params: change_params.merge(confirm_new_email: "x@y.z")
      expect(flash[:alert]).to eq("This confirmation email isn't matching the new email")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "refuses a malformed address before creating a token or sending anything, in either language" do
      login!(user)
      %i[en fr].each do |locale|
        expect(MailedLink).not_to receive(:request)
        post change_email_users_path(locale: locale), params: change_params.merge(new_email: "not-an-address", confirm_new_email: "not-an-address")
        expect(response).to redirect_to(settings_admin_path)
        expect(flash[:alert]).to eq(I18n.with_locale(locale) { User.email_shape_error("not-an-address") })
        expect(flash[:alert]).to be_present
        expect(flash[:alert]).not_to include("translation missing")
      end
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "missing addresses" do
      login!(user)
      post change_email_users_path, params: { current_password: password }
      expect(flash[:alert]).to eq("There was a problem with the email, please try sending the email again.")
    end

    it "the confirmation link requires a signed-in session (guest -> login)" do
      get confirm_edited_email_users_path, params: { token: user.generate_email_change_token(new_email) }
      expect(response).to have_http_status(:found)
      expect(response.location).to start_with("http://www.example.com/login?back_to=")
      expect(user.reload.email).not_to eq(new_email)
    end

    it "GET on the confirmation link only shows a confirmation page: nothing is applied or mailed" do
      login!(user)
      token = user.generate_email_change_token(new_email)
      get confirm_edited_email_users_path, params: { token: token }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(ERB::Util.html_escape(new_email))
      expect(confirm_form_token).to eq(token)
      expect(Nokogiri::HTML(response.body).at_css("form[action='/confirm_edited_email']")["method"]).to eq("post")
      expect(user.reload.email).not_to eq(new_email)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "POST applies the change and notifies the OLD address", :perform_jobs do
      old = user.email
      login!(user)
      post confirm_edited_email_users_path, params: { token: user.generate_email_change_token(new_email) }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("The email has been updated to #{new_email} !")
      expect(user.reload.email).to eq(new_email)
      expect(deliveries.size).to eq(1)
      expect(deliveries.first.to).to eq([old])
      expect(deliveries.first.subject).to eq("Makerepo | Email has changed")
    end

    it "works end to end from the emailed link", :perform_jobs do
      login!(user)
      post change_email_users_path, params: change_params
      token = CGI.unescape(deliveries.first.body.to_s[/confirm_edited_email\?token=([^"'&\s<]+)/, 1])
      get confirm_edited_email_users_path, params: { token: token }
      post confirm_edited_email_users_path, params: { token: confirm_form_token }
      expect(user.reload.email).to eq(new_email)
    end

    it "is single-use: the same token is refused once the address has changed" do
      login!(user)
      token = user.generate_email_change_token(new_email)
      post confirm_edited_email_users_path, params: { token: token }
      expect(user.reload.email).to eq(new_email)
      clear_enqueued_jobs
      deliveries.clear
      user.update_columns(email: "changed.again@example.com")
      post confirm_edited_email_users_path, params: { token: token }
      expect(flash[:alert]).to eq(expired_alert)
      expect(user.reload.email).to eq("changed.again@example.com")
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "dies with a password change (the token is bound to the account's token_version)" do
      token = user.generate_email_change_token(new_email)
      user.store_new_password!("An0ther-passw0rd#x")
      login!(user, pw: "An0ther-passw0rd#x")
      post confirm_edited_email_users_path, params: { token: token }
      expect(flash[:alert]).to eq(expired_alert)
      expect(user.reload.email).not_to eq(new_email)
    end

    it "expires after 24 hours" do
      login!(user)
      token = user.generate_email_change_token(new_email)
      travel 25.hours do
        login!(user)
        post confirm_edited_email_users_path, params: { token: token }
        expect(flash[:alert]).to eq(expired_alert)
      end
      expect(user.reload.email).not_to eq(new_email)
    end

    it "still works inside 24 hours" do
      login!(user)
      token = user.generate_email_change_token(new_email)
      travel 23.hours do
        post confirm_edited_email_users_path, params: { token: token }
      end
      expect(user.reload.email).to eq(new_email)
    end

    it "a POST from a different signed-in account is refused, and says so" do
      bystander = create(:user, :regular_user)
      login!(bystander)
      post confirm_edited_email_users_path, params: { token: user.generate_email_change_token(new_email) }
      expect(flash[:alert]).to eq(
        "This link was requested by a different account. Please sign in as the account that requested the change."
      )
      expect(user.reload.email).not_to eq(new_email)
      expect(bystander.reload.email).not_to eq(new_email)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "the confirmation page for a different signed-in account offers nothing to submit" do
      bystander = create(:user, :regular_user)
      login!(bystander)
      get confirm_edited_email_users_path, params: { token: user.generate_email_change_token(new_email) }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to start_with("This link was requested by a different account.")
    end

    it "legacy two-token links (user_token + email_token) are refused with the expired message" do
      login!(user)
      post confirm_edited_email_users_path,
           params: { user_token: verifier.generate(user.id),
                     email_token: Rails.application.message_verifier(:email).generate(new_email) }
      expect(flash[:alert]).to eq(expired_alert)
      expect(user.reload.email).not_to eq(new_email)
    end

    it "a token for another purpose does not change the email" do
      login!(user)
      post confirm_edited_email_users_path, params: { token: user.generate_token_for(:password_reset) }
      expect(flash[:alert]).to eq(expired_alert)
    end

    it "to a domain close to a common provider succeeds the first time" do
      login!(user)
      post confirm_edited_email_users_path, params: { token: user.generate_email_change_token("someone@mail.com") }
      expect(flash[:alert]).to be_nil
      expect(user.reload.email).to eq("someone@mail.com")
    end

    it "to a malformed address is refused with the shape error: no mail, no change" do
      original = user.email
      login!(user)
      post confirm_edited_email_users_path, params: { token: user.generate_email_change_token("not-an-address") }
      expect(flash[:alert]).to start_with("The email could not be updated: This email address is not valid. Please")
      expect(flash[:alert]).not_to include("already be used")
      expect(user.reload.email).to eq(original)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "to an address taken in the meantime fails cleanly: error flash, no mail, no change" do
      other = create(:user, :regular_user)
      original = user.email
      login!(user)
      post confirm_edited_email_users_path, params: { token: user.generate_email_change_token(other.email) }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to start_with("The email could not be updated")
      expect(flash[:notice]).to be_nil
      expect(user.reload.email).to eq(original)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "tells another account that opens an applied link no more than that it has expired" do
      login!(user)
      token = user.generate_email_change_token(new_email)
      post confirm_edited_email_users_path, params: { token: token }
      reset!
      login!(create(:user, :regular_user))
      post confirm_edited_email_users_path, params: { token: token }
      expect(flash[:alert]).to eq(expired_alert)
      expect(flash[:notice]).to be_nil
    end

    it "tampered token: generic alert and no change" do
      login!(user)
      post confirm_edited_email_users_path, params: { token: user.generate_email_change_token(new_email) + "x" }
      expect(flash[:alert]).to eq(expired_alert)
      expect(user.reload.email).not_to eq(new_email)
    end
  end

  describe "POST /unlock_account", mutant_expression: "UsersController#apply_unlock" do
    let(:locked_user) do
      create(:user, :regular_user, locked: true, locked_until: 1.hour.from_now, auth_attempts: 5)
    end
    let(:unlock_token) { locked_user.generate_token_for(:account_unlock) }

    it "unlocks the account and clears counters" do
      post unlock_account_users_path, params: { token: unlock_token }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("The account has been unlocked!")
      locked_user.reload
      expect(locked_user.locked).to be(false)
      expect(locked_user.auth_attempts).to eq(0)
      expect(locked_user.locked_until).to be_nil
    end

    it "is single-use: the link is refused once the account is unlocked" do
      # was silent on an already-unlocked account; the token is bound to the lock
      token = unlock_token
      post unlock_account_users_path, params: { token: token }
      post unlock_account_users_path, params: { token: token }
      expect(flash[:alert]).to eq(request_again_alert)
    end

    it "expires after 1 hour" do
      token = unlock_token
      travel 61.minutes do
        post unlock_account_users_path, params: { token: token }
      end
      expect(flash[:alert]).to eq(request_again_alert)
      expect(locked_user.reload.locked).to be(true)
    end

    it "unlocks a legacy-invalid account too (the unlock is written without validations)" do
      locked_user.update_columns(gender: "stale value")
      post unlock_account_users_path, params: { token: unlock_token }
      expect(flash[:notice]).to eq("The account has been unlocked!")
      expect(locked_user.reload.locked).to be(false)
      expect(locked_user.auth_attempts).to eq(0)
    end

    it "invalid token" do
      post unlock_account_users_path, params: { token: "nope" }
      expect(flash[:alert]).to eq(request_again_alert)
    end

    it "a legacy 'unlock' verifier token is refused with the expired message" do
      post unlock_account_users_path, params: { token: Rails.application.message_verifier("unlock").generate(locked_user.id) }
      expect(flash[:alert]).to eq(request_again_alert)
      expect(locked_user.reload.locked).to be(true)
    end

    it "a confirmation token does not unlock" do
      post unlock_account_users_path, params: { token: locked_user.generate_token_for(:email_confirmation) }
      expect(flash[:alert]).to eq(request_again_alert)
      expect(locked_user.reload.locked).to be(true)
    end

    it "works end to end from the emailed lockout link" do
      u = create(:user, :regular_user)
      perform_enqueued_jobs { u.lock_account! }
      expect(deliveries.size).to eq(1)
      token = deliveries.first.body.to_s[/token=([^"'&\s<]+)/, 1]
      post unlock_account_users_path, params: { token: CGI.unescape(token) }
      expect(u.reload.locked).to be(false)
    end
  end

  # The emailed GET links only show a page with a button; nothing is written or
  # sent until the button's POST.
  describe "GET confirm pages for emailed links",
    mutant_expression: [
      "UsersController#confirm",
      "UsersController#unlock_account",
      "UsersController#resend_confirmation",
      "SessionsController#resend_email_confirmation",
    ] do
    let(:unconfirmed) { create(:user, :regular_user_not_confirmed) }
    let(:locked_user) do
      create(:user, :regular_user, locked: true, locked_until: 1.hour.from_now, auth_attempts: 5)
    end

    def button_form(path)
      Nokogiri::HTML(response.body).at_css("form[action='#{path}']")
    end

    it "GET /confirm with a valid token shows a confirm button and changes nothing" do
      token = unconfirmed.generate_token_for(:email_confirmation)
      get confirm_users_path, params: { token: token }
      expect(response).to have_http_status(:ok)
      expect(button_form("/confirm")["method"]).to eq("post")
      expect(button_form("/confirm").at_css("input[name='token']")["value"]).to eq(token)
      expect(button_form("/confirm").at_css("input[name='authenticity_token']")).to be_present
      expect(unconfirmed.reload.confirmed).to be(false)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "GET /confirm with a bad or expired token shows the expired alert and changes nothing" do
      token = unconfirmed.generate_token_for(:email_confirmation)
      travel(73.hours) { get confirm_users_path, params: { token: token } }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(expired_alert)
      get confirm_users_path, params: { token: "nope" }
      expect(flash[:alert]).to eq(expired_alert)
      expect(unconfirmed.reload.confirmed).to be(false)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "GET /unlock_account with a valid token shows an unlock button and changes nothing" do
      token = locked_user.generate_token_for(:account_unlock)
      get unlock_account_users_path, params: { token: token }
      expect(response).to have_http_status(:ok)
      expect(button_form("/unlock_account")["method"]).to eq("post")
      expect(button_form("/unlock_account").at_css("input[name='token']")["value"]).to eq(token)
      locked_user.reload
      expect(locked_user.locked).to be(true)
      expect(locked_user.auth_attempts).to eq(5)
    end

    it "GET /unlock_account with a bad token shows the expired alert and changes nothing" do
      get unlock_account_users_path, params: { token: "nope" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(request_again_alert)
      expect(locked_user.reload.locked).to be(true)
    end

    it "GET /resend_confirmation shows a send button and mails nothing" do
      u = create(:user, :regular_user_not_confirmed)
      perform_enqueued_jobs { get resend_confirmation_users_path, params: { user: { email: u.email } } }
      expect(response).to have_http_status(:ok)
      form = button_form("/resend_confirmation")
      expect(form["method"]).to eq("post")
      expect(form.at_css("input[name='user[email]']")["value"]).to eq(u.email)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "GET /resend_confirmation without an address sends the visitor to the resend form" do
      get resend_confirmation_users_path
      expect(response).to redirect_to(resend_email_confirmation_path)
      get resend_confirmation_users_path, params: { user: "nobody@example.com" }
      expect(response).to redirect_to(resend_email_confirmation_path)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "the resend form posts" do
      get resend_email_confirmation_path
      expect(button_form("/resend_confirmation")["method"]).to eq("post")
    end
  end
end
