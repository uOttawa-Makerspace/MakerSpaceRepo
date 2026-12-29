# frozen_string_literal: true

require "rails_helper"

# Characterization spec for SessionsController (chunk 9 "Identity").
# Pins login failure, lockout, expiry and last_seen_at as they behave today.
#
# Environment notes:
# * Auth is a custom cookie session (no Devise); expiry is driven with time travel.
# * test env uses :null_store, so `rate_limit` on login_authentication never
#   throttles here (not pinnable without changing config).
# * Net::HTTP is blocked (ShopSpecHelpers) so no external call can slip through.

RSpec.describe "Sessions (HTTP contract)", type: :request, mutant_expression: "SessionsController*" do
  include ActiveSupport::Testing::TimeHelpers

  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user) }

  before { block_external_http! }

  def login!(u, pw: password)
    post login_authentication_path, params: { username_email: u.username, password: pw }
  end

  # What an admin's lock/unlock does, through the real endpoint (a lock bumps token_version).
  def admin_toggle_lock!(target)
    admin = User.where(role: "admin").first || create(:user, :admin)
    sess = open_session
    sess.post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
    sess.put toggle_lock_user_admin_users_path, params: { id: target.id }
  end

  def deliveries
    ActionMailer::Base.deliveries
  end

  describe "POST /login_authentication password hash cost" do
    around do |example|
      original = BCrypt::Engine.cost
      BCrypt::Engine.cost = 5
      example.run
    ensure
      BCrypt::Engine.cost = original
    end

    it "stores the password again at the current cost after a successful sign-in, and keeps the session" do
      user
      login!(user)
      expect(response).to redirect_to(root_path)
      stored = BCrypt::Password.new(user.reload.password)
      expect(stored.cost).to eq(5)
      expect(stored).to eq(password)
      get root_path
      expect(session[:user_id]).to eq(user.id)
    end

    it "changes nothing after a wrong password" do
      hash = user.password
      login!(user, pw: "wrong")
      expect(user.reload.password).to eq(hash)
    end
  end

  describe "GET /login", mutant_expression: "SessionsController#login" do
    it "renders the form for a guest" do
      get login_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("username_email")
    end

    it "redirects a signed-in user to root" do
      login!(user)
      get login_path
      expect(response).to redirect_to(root_path)
    end
  end

  describe "POST /login_authentication (success)", mutant_expression: "SessionsController#login_authentication" do
    it "signs in by username and redirects to root" do
      login!(user)
      expect(response).to redirect_to(root_path)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
    end

    it "signs in by email, case-insensitively" do
      post login_authentication_path,
           params: { username_email: user.email.upcase, password: password }
      expect(response).to redirect_to(root_path)
    end

    it "honours a relative back_to" do
      post login_authentication_path,
           params: { username_email: user.username, password: password, back_to: "/lockers" }
      expect(response).to redirect_to("/lockers")
    end

    it "ignores an external or protocol-relative back_to and lands on root" do
      ["https://evil.example/phish", "//evil.example/phish"].each do |bad|
        post login_authentication_path,
             params: { username_email: user.username, password: password, back_to: bad }
        expect(response).to redirect_to(root_path)
        delete perform_logout_path
      end
    end

    it "sets last_signed_in_time and resets auth_attempts" do
      user.update_columns(auth_attempts: 3)
      login!(user)
      user.reload
      expect(user.auth_attempts).to eq(0)
      expect(user.last_signed_in_time).to be_within(1.minute).of(Time.current)
    end

    it "returns user json plus a JWT token for json requests" do
      post login_authentication_path,
           params: { username_email: user.username, password: password },
           as: :json
      body = JSON.parse(response.body)
      expect(response).to have_http_status(:ok)
      expect(body["signed_in"]).to eq(true)
      expect(body["token"]).to be_present
      expect(body["user"]["username"]).to eq(user.username)
    end

    it "never includes the password hash or access token in the json user payload" do
      # User#serializable_hash excludes password and access_token
      post login_authentication_path,
           params: { username_email: user.username, password: password },
           as: :json
      payload = JSON.parse(response.body)["user"]
      expect(payload).not_to have_key("password")
      expect(payload).not_to have_key("access_token")
      expect(payload["username"]).to eq(user.username)
    end
  end

  describe "POST /login_authentication (failure)", mutant_expression: "SessionsController#login_authentication" do
    it "unknown user: 422 + the generic message" do
      post login_authentication_path, params: { username_email: "nobody", password: "x" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("Incorrect username, email or password.")
    end

    it "unknown user json" do
      post login_authentication_path,
           params: { username_email: "nobody", password: "x" }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)).to eq(
        "error" => "Incorrect username, email or password."
      )
    end

    it "wrong password: 422, the same message as an unknown user, and the counter increments" do
      login!(user, pw: "wrong")
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("Incorrect username, email or password.")
      expect(user.reload.auth_attempts).to eq(1)
    end

    it "wrong password does not report remaining attempts (that would show the account exists)" do
      2.times { login!(user, pw: "wrong") }
      expect(flash[:alert]).to eq("Incorrect username, email or password.")
    end

    it "wrong password and unknown user give the same json answer" do
      post login_authentication_path, params: { username_email: user.username, password: "wrong" }, as: :json
      known = [response.status, response.body]
      post login_authentication_path, params: { username_email: "nobody", password: "wrong" }, as: :json
      expect([response.status, response.body]).to eq(known)
    end

    it "locks the account on the 5th failure and emails an unlock link; that failure gets the generic message" do
      perform_enqueued_jobs do
        4.times { login!(user, pw: "wrong") }
        login!(user, pw: "wrong")
      end
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("Incorrect username, email or password.")
      user.reload
      expect(user.locked).to be(true)
      expect(user.auth_attempts).to eq(5)
      expect(user.locked_until).to be_within(10.seconds).of(5.minutes.from_now)
      expect(deliveries.size).to eq(1)
      expect(deliveries.first.to).to eq([user.email])
      expect(deliveries.first.subject).to eq("Unlock your MakerRepo Account")
    end

    it "the lockout-triggering failure also gets the generic message for json" do
      user.update_columns(auth_attempts: 4)
      post login_authentication_path,
           params: { username_email: user.username, password: "wrong" }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)["error"]).to eq("Incorrect username, email or password.")
      expect(user.reload.locked).to be(true)
    end

    it "locked json response carries the support email" do
      user.update_columns(locked: true, locked_until: 5.minutes.from_now, auth_attempts: 5)
      post login_authentication_path,
           params: { username_email: user.username, password: password }, as: :json
      body = JSON.parse(response.body)
      expect(response).to have_http_status(:unprocessable_content)
      expect(body["support_email"]).to eq("uottawa.makerepo@gmail.com")
      expect(body["error"]).to include("locked")
    end

    it "rejects even the correct password while locked (html: 422 re-render with a flash.now)" do
      user.update_columns(locked: true, locked_until: 5.minutes.from_now, auth_attempts: 5)
      login!(user)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to include("locked due to too many failed login attempts").and include("unlock link in your email").and include("or wait")
      get login_path
      expect(flash[:alert]).to be_nil # flash.now: it does not leak into the next request
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end

    it "auto-unlocks after locked_until passes and lets the user in" do
      user.update_columns(locked: true, locked_until: 1.minute.ago, auth_attempts: 5)
      login!(user)
      expect(response).to redirect_to(root_path)
      user.reload
      expect(user.locked).to be(false)
      expect(user.auth_attempts).to eq(0)
    end
  end

  describe "a failed login while already signed in", mutant_expression: "SessionsController#login_authentication" do
    it "re-renders login under the signed-in header and keeps the session" do
      user = create(:user, :regular_user)
      login!(user)
      post login_authentication_path, params: { username_email: "nobody", password: "x" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(user.username)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
    end
  end

  describe "unconfirmed / inactive / soft-deleted accounts",
    mutant_expression: ["SessionsController#login_authentication", "SessionsController#check_signed_in"] do
    it "unconfirmed: re-renders login with a resend link, not signed in" do
      u = create(:user, :regular_user_not_confirmed)
      login!(u)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("resend_email_confirmation")
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end

    it "unconfirmed json: 422 'Account not confirmed'" do
      u = create(:user, :regular_user_not_confirmed)
      post login_authentication_path,
           params: { username_email: u.username, password: password }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to eq("Account not confirmed")
    end

    it "deactivated users cannot sign in (html: login re-rendered with an alert, no session)" do
      # a deactivated user (deactivated_at) is refused sign-in with the locked/unconfirmed refusal shape
      u = create(:user, :regular_user, deactivated_at: Time.current)
      login!(u)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("login")
      expect(flash[:alert]).to start_with("This account has been deactivated. Please contact uottawa.makerepo@gmail.com.")
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end

    it "inactive users: json login is refused with an error and support email, and no token" do
      u = create(:user, :regular_user, deactivated_at: Time.current)
      post login_authentication_path, params: { username_email: u.username, password: password }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      body = JSON.parse(response.body)
      expect(body["error"]).to start_with("This account has been deactivated. Please contact uottawa.makerepo@gmail.com.")
      expect(body["support_email"]).to eq("uottawa.makerepo@gmail.com")
      expect(body).not_to have_key("token")
    end

    it "a wrong password for an inactive user is still the generic message (no status leak)" do
      u = create(:user, :regular_user, deactivated_at: Time.current)
      login!(u, pw: "wrong")
      expect(flash[:alert]).to eq("Incorrect username, email or password.")
    end

    it "an existing cookie session of a user who is deactivated is ended on the next request" do
      login!(user)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
      User.unscoped.where(id: user.id).update_all(deactivated_at: Time.current)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end

    it "a cookie session of a user who gets ADMIN-locked mid-session is ended, and stays dead after unlocking" do
      # an admin lock bumps token_version, so sessions end for good
      login!(user)
      admin_toggle_lock!(user)
      expect(user.reload.locked).to be(true)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
      expect(session[:user_id]).to be_nil
      admin_toggle_lock!(user)
      expect(user.reload.locked).to be(false)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
      login!(user)
      expect(response).to redirect_to(root_path)
    end

    it "a cookie session survives the brute-force lockout (five wrong passwords by anyone)" do
      login!(user)
      5.times { open_session.post login_authentication_path, params: { username_email: user.username, password: "wrong" } }
      expect(user.reload.locked).to be(true)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
    end

    it "a JWT survives the brute-force lockout, but a new login is refused while it lasts" do
      tok = user.token
      5.times { open_session.post login_authentication_path, params: { username_email: user.username, password: "wrong" } }
      expect(user.reload.locked).to be(true)
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{tok}" }
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
      login!(user)
      expect(response).not_to redirect_to(root_path)
    end

    it "a lock without an end (locked_until nil) refuses the login instead of raising, html and json" do
      # login_authentication compared nil < now (a 500) for this valid admin-lock state
      user.update_columns(locked: true, locked_until: nil)
      login!(user)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to include("locked")
      post login_authentication_path, params: { username_email: user.username, password: password }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)["error"]).to include("locked").and(satisfy { |m| !m.include?("wait") })
    end

    it "an admin lock (99 years) is not described as a 99-year wait, html and json" do
      user.update_columns(locked: true, locked_until: 99.years.from_now, auth_attempts: 5)
      login!(user)
      expect(flash[:alert]).to include("locked").and(satisfy { |m| !m.include?("wait") && !m.include?("years") })
      post login_authentication_path, params: { username_email: user.username, password: password }, as: :json
      expect(JSON.parse(response.body)["error"]).to include("locked").and(satisfy { |m| !m.include?("wait") && !m.include?("years") })
    end

    it "a lock in effect shows the locked wording only after the correct password" do
      user.update_columns(locked: true, locked_until: 3.minutes.from_now, auth_attempts: 5)
      post login_authentication_path, params: { username_email: user.username, password: password }, as: :json
      expect(JSON.parse(response.body)["error"]).to start_with("Your account has been locked").and include("wait")
      expect(session[:user_id]).to be_nil
      expect(user.reload.auth_attempts).to eq(5)
    end

    it "a wrong password for a locked account gets the generic message, html and json, and counts nothing" do
      user.update_columns(locked: true, locked_until: 3.minutes.from_now, auth_attempts: 5)
      login!(user, pw: "wrong")
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("Incorrect username, email or password.")
      post login_authentication_path, params: { username_email: user.username, password: "wrong" }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)).to eq("error" => "Incorrect username, email or password.")
      expect(user.reload).to have_attributes(locked: true, auth_attempts: 5)
    end

    it "an unknown account gets the same answer as a locked account with a wrong password" do
      user.update_columns(locked: true, locked_until: 3.minutes.from_now, auth_attempts: 5)
      post login_authentication_path, params: { username_email: user.username, password: "wrong" }, as: :json
      locked_answer = [response.status, response.body]
      post login_authentication_path, params: { username_email: "nobody", password: "wrong" }, as: :json
      expect([response.status, response.body]).to eq(locked_answer)
    end

    it "five wrong passwords lock a legacy-invalid account over HTTP too" do
      user.update_columns(username: "old_user_name_longer_than_20", gender: "stale value")
      5.times { open_session.post login_authentication_path, params: { username_email: user.username, password: "wrong" } }
      user.reload
      expect(user.locked).to be(true)
      expect(user.locked_until).to be_present
    end

    it "a lapsed timed lockout is cleared and persisted even when the stored hash contains the username" do
      u = create(:user, :regular_user, username: "hunterxsmith")
      u.update_columns(password: "$2a$12$" + ("a" * 22) + "hunterxsmith" + ("b" * 19),
                       locked: true, locked_until: 1.minute.ago, auth_attempts: 5)
      post login_authentication_path, params: { username_email: u.username, password: "wrong" }
      u.reload
      expect(u.locked).to be(false)
      expect(u.auth_attempts).to be <= 1 # reset to 0 by the unlock, then the wrong password counted once
    end

    it "a lock that has lapsed no longer ends the session" do
      login!(user)
      user.update_columns(locked: true, locked_until: 1.minute.ago)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
    end

    it "an existing JWT of a deactivated user is rejected as well" do
      tok = user.token
      User.unscoped.where(id: user.id).update_all(deactivated_at: Time.current)
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{tok}" }
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end

    it "soft-deleted users cannot log in (default_scope hides them: the generic message)" do
      u = create(:user, :regular_user, deleted: true)
      login!(u)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("Incorrect username, email or password.")
    end

    it "a session of a user who is soft-deleted afterwards is ended cleanly on the next request" do
      # the session user is looked up with find_by and a missing/deleted user signs the session out
      login!(user)
      user.update_columns(deleted: true)
      get settings_profile_path
      expect(response).to redirect_to(login_path(back_to: "/settings/profile"))
      expect(session[:user_id]).to be_nil
    end

    it "a session whose user row is gone does not crash any page, the login page included" do
      login!(user)
      user.delete
      get login_path
      expect(response).to have_http_status(:ok)
      expect(session[:user_id]).to be_nil
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end
  end

  describe "GET /check_signed_in", mutant_expression: "SessionsController#check_signed_in" do
    it "guest" do
      get check_signed_in_path
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq("signed_in" => "false")
    end

    it "signed in returns user + token" do
      login!(user)
      get check_signed_in_path
      body = JSON.parse(response.body)
      expect(body["signed_in"]).to eq("true")
      expect(body["token"]).to be_present
      expect(body["user"]["id"]).to eq(user.id)
    end

    it "accepts a Bearer JWT instead of a cookie session" do
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{user.token}" }
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
    end

    def bearer(tok)
      { "Authorization" => "Bearer #{tok}" }
    end

    def jwt_signed_in?(tok)
      get check_signed_in_path, headers: bearer(tok)
      JSON.parse(response.body)["signed_in"] == "true"
    end

    def legacy_token(u, exp: 14.days.from_now.to_i)
      JWT.encode({ user_id: u.id, exp: exp }, Rails.application.credentials.secret_key_base, "HS256")
    end

    it "embeds the user's token_version as ver" do
      payload, = JWT.decode(user.token, nil, false)
      expect(payload["ver"]).to eq(0)
    end

    it "a JWT survives a plain logout (logout ends only that session)" do
      # plain logout does not bump token_version; only password change/reset revoke tokens
      tok = user.token
      login!(user)
      get logout_path
      expect(jwt_signed_in?(tok)).to be(true)
    end

    it "a JWT issued before the deploy (no ver claim) still works" do
      expect(jwt_signed_in?(legacy_token(user))).to be(true)
    end

    it "a JWT is revoked by a password change" do
      # the token carries ver; a password change bumps token_version
      tok = user.token
      user.pword = "SomethingElse1!x"
      user.save!
      expect(user.reload.token_version).to eq(1)
      expect(jwt_signed_in?(tok)).to be(false)
      expect(jwt_signed_in?(legacy_token(user))).to be(false)
      expect(jwt_signed_in?(user.token)).to be(true)
    end

    it "a legacy (no ver) token is rejected once the version is bumped" do
      user.update_columns(token_version: 1)
      expect(jwt_signed_in?(legacy_token(user))).to be(false)
    end

    it "rejects a JWT of a user that no longer exists" do
      tok = user.token
      user.delete
      expect(jwt_signed_in?(tok)).to be(false)
    end

    it "rejects a JWT of a soft-deleted user" do
      tok = user.token
      user.update_columns(deleted: true)
      expect(jwt_signed_in?(tok)).to be(false)
    end

    it "rejects a JWT of an admin-locked user and keeps rejecting it after the unlock (a new login works)" do
      tok = user.token
      admin_toggle_lock!(user)
      expect(jwt_signed_in?(tok)).to be(false)
      admin_toggle_lock!(user)
      expect(jwt_signed_in?(tok)).to be(false)
      post login_authentication_path, params: { username_email: user.username, password: password }, as: :json
      expect(jwt_signed_in?(JSON.parse(response.body)["token"])).to be(true)
    end

    it "a login is refused while an admin lock lasts, for html and json" do
      admin_toggle_lock!(user)
      login!(user)
      expect(response).not_to redirect_to(root_path)
      post login_authentication_path, params: { username_email: user.username, password: password }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(JSON.parse(response.body)["support_email"]).to be_present
    end

    it "accepts a JWT during a timed (brute-force) lockout and after it has lapsed" do
      tok = user.token
      user.update_columns(locked: true, locked_until: 4.minutes.from_now)
      expect(jwt_signed_in?(tok)).to be(true)
      user.update_columns(locked_until: 1.minute.ago)
      expect(jwt_signed_in?(tok)).to be(true)
    end

    it "rejects a JWT of an inactive user" do
      tok = user.token
      User.unscoped.where(id: user.id).update_all(deactivated_at: Time.current)
      expect(jwt_signed_in?(tok)).to be(false)
    end

    it "rejects an expired JWT" do
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{user.token(1.hour.ago.to_i)}" }
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end

    it "rejects a tampered JWT" do
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{user.token}x" }
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end
  end

  describe "session hygiene" do
    def session_id
      request.session.id.to_s
    end

    it "issues a new session id on sign-in (session fixation)" do
      get login_path
      before = session_id
      login!(user)
      expect(session_id).not_to eq(before)
    end

    it "keeps the locale across sign-in and across sign-out" do
      get login_path(locale: "fr")
      login!(user)
      get check_signed_in_path
      expect(session[:locale].to_s).to eq("fr")
      get logout_path
      get check_signed_in_path
      expect(session[:locale].to_s).to eq("fr")
    end

    it "a failed sign-in keeps the session" do
      get login_path
      before = session_id
      login!(user, pw: "wrong")
      expect(session_id).to eq(before)
    end

    it "sign-out issues a new session id and drops the user" do
      login!(user)
      before = session_id
      get logout_path
      expect(session_id).not_to eq(before)
      expect(session[:user_id]).to be_nil
    end

    it "a Bearer request does not mint a cookie session" do
      get check_signed_in_path, headers: { "Authorization" => "Bearer #{user.token}" }
      expect(JSON.parse(response.body)["user"]["id"]).to eq(user.id)
      expect(session[:user_id]).to be_nil
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end

    it "Bearer authenticates a protected endpoint without a cookie" do
      get settings_admin_path, headers: { "Authorization" => "Bearer #{user.token}" }
      expect(response).to have_http_status(:ok)
    end
  end

  describe "cookie sessions and token_version" do
    let(:new_pw) { "NewPassw0rd!x#9" }

    def attacker
      @attacker ||= open_session.tap do |sess|
        sess.post login_authentication_path, params: { username_email: user.username, password: password }
      end
    end

    def attacker_signed_in?
      attacker.get check_signed_in_path
      JSON.parse(attacker.response.body)["signed_in"] == "true"
    end

    it "stores the token_version in the session at sign-in" do
      user.update_columns(token_version: 3)
      login!(user)
      expect(session[:token_version]).to eq(3)
    end

    it "a session opened before a password change is rejected afterwards and cannot mint a JWT" do
      # cookie sessions are checked against token_version too
      expect(attacker_signed_in?).to be(true)
      login!(user)
      patch change_password_user_path(user.username),
            params: { user: { old_password: password, password: new_pw, password_confirmation: new_pw } }
      expect(attacker_signed_in?).to be(false)
      expect(JSON.parse(attacker.response.body)).not_to have_key("token")
    end

    it "the session that changes the password stays signed in" do
      login!(user)
      patch change_password_user_path(user.username),
            params: { user: { old_password: password, password: new_pw, password_confirmation: new_pw } }
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
      expect(session[:token_version]).to eq(1)
    end

    it "a session opened before a password reset is rejected afterwards" do
      expect(attacker_signed_in?).to be(true)
      patch reset_password_confirmation_users_path,
            params: { token: user.generate_token_for(:password_reset), password: new_pw, password_confirmation: new_pw }
      expect(attacker_signed_in?).to be(false)
    end

    it "a signed-in user who resets their own password stays signed in" do
      login!(user)
      patch reset_password_confirmation_users_path,
            params: { token: user.generate_token_for(:password_reset), password: new_pw, password_confirmation: new_pw }
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
    end

    it "a session from before the deploy (no token_version key) counts as version 0" do
      login!(user)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("true")
      user.update_columns(token_version: 1)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end
  end

  describe "GET /logout", mutant_expression: "SessionsController#logout" do
    it "clears the session and redirects to root" do
      login!(user)
      get logout_path
      expect(response).to redirect_to(root_path)
      get check_signed_in_path
      expect(JSON.parse(response.body)["signed_in"]).to eq("false")
    end

    it "json" do
      get logout_path, as: :json
      expect(JSON.parse(response.body)).to eq("logout" => "true")
    end

    # GET /logout is kept for MakerRepoApp (frontend-api-inventory.md row 3) until it ships POST logout
    it "is still routable as a GET" do
      expect(Rails.application.routes.recognize_path("/logout", method: :get)[:action]).to eq("logout")
    end
  end

  describe "POST and DELETE /logout", mutant_expression: "SessionsController#logout" do
    # the site's own UI logs out with DELETE; POST works too
    %i[post delete].each do |verb|
      it "#{verb.to_s.upcase} clears the session and redirects to root" do
        login!(user)
        send(verb, logout_path)
        expect(response).to redirect_to(root_path)
        get check_signed_in_path
        expect(JSON.parse(response.body)["signed_in"]).to eq("false")
      end

      it "#{verb.to_s.upcase} answers json" do
        login!(user)
        send(verb, logout_path, as: :json)
        expect(JSON.parse(response.body)).to eq("logout" => "true")
      end
    end

    it "renders the sign-out controls as DELETE forms, not links, in the header and home panel" do
      login!(user)
      get root_path
      doc = Nokogiri::HTML5(response.body)
      forms = doc.css(%(form[action="/logout"]))
      expect(forms).not_to be_empty
      forms.each { |f| expect(f.at_css("input[name=_method]")["value"]).to eq("delete") }
      expect(doc.css(%(a[href="/logout"]))).to be_empty
    end
  end

  describe "session expiry (72h sliding)" do
    it "keeps the session within 72h of the last request" do
      login!(user)
      travel 71.hours do
        get check_signed_in_path
        expect(JSON.parse(response.body)["signed_in"]).to eq("true")
      end
    end

    it "slides: activity refreshes the window" do
      login!(user)
      travel 60.hours do
        get check_signed_in_path
      end
      travel 120.hours do
        get check_signed_in_path
        expect(JSON.parse(response.body)["signed_in"]).to eq("true")
      end
    end

    it "signs out after 72h of inactivity, silently (no flash, no redirect)" do
      login!(user)
      travel 73.hours do
        get check_signed_in_path
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)["signed_in"]).to eq("false")
        expect(flash[:alert]).to be_nil
      end
    end

    it "an expired staff cookie sent with a non-staff user's Bearer JWT is that non-staff user, not staff" do
      # An expired session is not memoized as current_user for the request that expired it,
      # so signed_in? follows the Bearer token of the valid user.
      create(:space)
      staff = create(:user, :staff)
      login!(staff)
      bearer = { "Authorization" => "Bearer #{user.token}" }
      travel 73.hours do
        get staff_dashboard_index_path, headers: bearer
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end
    end

    it "the same request with only the expired staff cookie is sent to login" do
      login!(create(:user, :staff))
      travel 73.hours do
        get staff_dashboard_index_path
        expect(response).to redirect_to(login_path(back_to: "/staff_dashboard"))
      end
    end

    it "a non-expired staff cookie still reaches the staff area" do
      create(:space)
      login!(create(:user, :staff))
      travel 71.hours do
        get staff_dashboard_index_path
        expect(response).to have_http_status(:ok)
      end
    end

    it "a protected page after expiry redirects to login with back_to and no flash" do
      login!(user)
      travel 73.hours do
        get settings_profile_path
        expect(response).to redirect_to(login_path(back_to: "/settings/profile"))
        expect(flash[:alert]).to be_nil
      end
    end

    it "a JWT session outlives cookie expiry (token valid 14 days)" do
      tok = user.token
      travel 100.hours do
        get check_signed_in_path, headers: { "Authorization" => "Bearer #{tok}" }
        expect(JSON.parse(response.body)["signed_in"]).to eq("true")
      end
    end
  end

  describe "last_seen_at (ApplicationController#set_last_seen_at)",
    mutant_expression: "ApplicationController#set_last_seen_at" do
    it "is set on the first request after login" do
      login!(user)
      expect(user.reload.last_seen_at).to be_nil
      get settings_profile_path
      expect(user.reload.last_seen_at).to be_within(1.minute).of(Time.current)
    end

    it "is not rewritten within 15 minutes" do
      stamp = 5.minutes.ago.change(usec: 0)
      user.update_columns(last_seen_at: stamp)
      login!(user)
      get settings_profile_path
      expect(user.reload.last_seen_at).to eq(stamp)
    end

    it "is refreshed once older than 15 minutes" do
      user.update_columns(last_seen_at: 20.minutes.ago)
      login!(user)
      get settings_profile_path
      expect(user.reload.last_seen_at).to be > 1.minute.ago
    end
  end

  describe "GET /resend_email_confirmation", mutant_expression: "SessionsController#resend_email_confirmation" do
    it "renders for guests" do
      get resend_email_confirmation_path(email: "a@b.c")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("a@b.c")
    end
  end
end
