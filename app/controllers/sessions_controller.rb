# frozen_string_literal: true

class SessionsController < ApplicationController
  include ActionView::Helpers::DateHelper

  before_action :current_user, only: [:login]
  # Signing out ends a role preview with the session, so it is allowed while previewing.
  skip_before_action :refuse_changes_while_previewing, only: :logout
  before_action :repository_unlocks
  # Password-guess budget shared with SamlIdpController (same limit, window and
  # cache key), so the two sign-in surfaces cannot be alternated to double it.
  SIGN_IN_RATE_LIMIT = { to: 10, within: 3.minutes, scope: "password-sign-in" }.freeze

  rate_limit(**SIGN_IN_RATE_LIMIT, only: :login_authentication, with: -> { too_many_sign_ins })

  SUPPORT_EMAIL = "uottawa.makerepo@gmail.com"
  INVALID_CREDENTIALS_MESSAGE = "Incorrect username, email or password."
  
  def login_authentication
    signed_in_user = sign_in(params[:username_email], params[:password])
    # A refused attempt leaves whoever is already signed in as the current user (the
    # page header is drawn for them); a guest stays a blank User.
    @user = signed_in_user || current_user

    respond_to do |format|
      if signed_in_user
        @user.update(last_signed_in_time: DateTime.now)
        format.html { redirect_to(safe_back_to || root_path) }
        format.json do
          render json: {
                   user: @user.staff_app_session_json,
                   signed_in: true,
                   token: @user.token
                 }
        end
      elsif @sign_in_refusal == :locked
        locked_user = User.username_or_email(params[:username_email])
        format.html do
          flash.now[:alert] = t("sessions.refusals.locked_html",
                                contact_link: view_context.link_to(t("sessions.refusals.contact_administrator"),
                                                                   "mailto:#{SUPPORT_EMAIL}?subject=Account%20Locked",
                                                                   class: "text-primary"),
                                wait: page_lock_wait(locked_user))
          render :login, status: :unprocessable_content
        end
        format.json do
          render json: {
                   error: CredentialAuthenticator.locked_message(locked_user, support_email: SUPPORT_EMAIL),
                   support_email: SUPPORT_EMAIL
                 },
                 status: :unprocessable_content
        end
      elsif @sign_in_refusal == :unconfirmed
        format.html do
          flash.now[:alert] = t("sessions.refusals.unconfirmed_html",
                                resend_link: view_context.link_to(t("sessions.refusals.resend_here"),
                                                                  resend_email_confirmation_path(email: params[:username_email]),
                                                                  class: "text-primary"))
          render :login
        end
        format.json do
          render json: "Account not confirmed", status: :unprocessable_content
        end
      elsif @sign_in_refusal == :inactive
        # :inactive is the refusal's name in the CredentialAuthenticator contract (kept, with the API
        # code account_inactive); it means deactivated (users.deactivated_at).
        inactive_message = I18n.t("sessions.account_deactivated", support_email: SUPPORT_EMAIL)
        format.html do
          flash.now[:alert] = inactive_message
          render :login
        end
        format.json do
          render json: { error: inactive_message, support_email: SUPPORT_EMAIL },
                 status: :unprocessable_content
        end
      else
        # An unknown account and a wrong password get the same answer.
        format.html do
          flash.now[:alert] = t("sessions.refusals.invalid_credentials")
          render :login, status: :unprocessable_content
        end
        format.json { render json: { error: INVALID_CREDENTIALS_MESSAGE }, status: :unprocessable_content }
      end
    end
  end

  def check_signed_in
    if signed_in?
      render json: {
               signed_in: "true",
               user: @user.staff_app_session_json,
               token: @user.token
             }
    else
      render json: { signed_in: "false" }
    end
  end

  def login
    redirect_to root_path if signed_in?
  end

  def logout
    leaving = current_user
    sign_out
    leaving.disconnect_cable! if leaving.persisted?
    @user = User.new
    respond_to do |format|
      format.html { redirect_to root_path }
      format.json { render json: { logout: "true" } }
    end
  end

  def resend_email_confirmation
    @email = params[:email]
  end

  private

  # A request Rails reads as one for a page (a browser's, Turbo's, one without an Accept) gets the sign-in page
  # again, with the username kept. A JSON request, as the staff app sends it, gets the JSON error; json is declared
  # first so that a bare "Accept: */*" gets it too.
  def too_many_sign_ins
    respond_to do |format|
      format.json { render_too_many_sign_ins_json }
      format.html do
        # The page header is drawn for whoever is signed in, as in login_authentication.
        @user = current_user
        flash.now[:alert] = t("saml.login.too_many_requests")
        render :login, status: :too_many_requests
      end
      format.any { render_too_many_sign_ins_json }
    end
  end

  def render_too_many_sign_ins_json
    render json: { error: "Too many requests" }, status: :too_many_requests, content_type: "application/json"
  end

  MAIL_PER_ADDRESS_LIMIT = 3 # mails per address per hour, per kind of mail

  # Counts only the mails actually sent to an address, so unknown or ineligible addresses
  # cannot use up a real account's budget. The answer to the caller is the same either way.
  def mail_budget_left?(kind, email)
    key = "rate-limit:users:#{kind}-email:#{Digest::SHA256.hexdigest(email)}"
    RateLimitCounter.increment(key, 1, expires_in: 1.hour) <= MAIL_PER_ADDRESS_LIMIT
  end

  def repository_unlocks
    RepositoryUnlocks.new(session)
  end

  # The one private-repository rule: admin, staff, the owner or a member
  # (user_id / repository.users), or the repository's password of now typed
  # this session (RepositoryUnlocks).
  def repository_unlocked?(repository)
    repository_unlocks.unlocked?(repository) || @user.staff? ||
      repository.editable_by?(@user)
  end

  # Redirects to the password page when a private repository is still locked.
  def ensure_repository_unlocked(repository)
    return if repository.nil? || open_to_caller?(repository)

    redirect_to password_entry_repository_path(denial_username(repository), repository.id)
  end

  # For an action whose address must name the owner of @repository. Run it after the permission checks
  # (ensure_repository_unlocked).
  def require_owner_address
    raise ActiveRecord::RecordNotFound unless @repository.addressed_as?(params.fetch(:user_username))
  end

  # The username a redirect about this repository may carry. A repository the caller cannot open is addressed
  # with the username the request used (or the caller's own), never the owner's.
  def denial_username(repository)
    return repository.user_username if open_to_caller?(repository)

    params[:user_username].presence || @user&.username.presence || "repositories"
  end

  # Where a refused action sends the caller back to.
  def denial_address(repository)
    repository_path(denial_username(repository), open_to_caller?(repository) ? repository.slug : repository.id)
  end

  def open_to_caller?(repository)
    !repository.private? || repository_unlocked?(repository)
  end
end
