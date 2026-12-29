# frozen_string_literal: true

# Applied to the stock ActiveStorage::DirectUploadsController (see
# config/initializers/direct_uploads_authentication.rb). The stock controller
# inherits from ActiveStorage::BaseController, not ApplicationController, so none
# of the app's auth applies to it. Every direct-upload form in the app is an HTML
# form behind a login (the React app and Design Day app do not use direct upload;
# see frontend-api-inventory.md), so a signed-in user is required and the declared
# size is capped before a blob row / signed URL is issued.
#
# Note: signed_in? also accepts a Bearer JWT, but
# ActiveStorage::BaseController's protect_from_forgery rejects a Bearer-only POST in
# production (no CSRF token), so in practice this is a session-cookie flow.
require Rails.root.join("lib/jwt_authenticator")

module DirectUploadAuthentication
  extend ActiveSupport::Concern

  MAX_BYTE_SIZE = 1.gigabyte
  # What the stock action needs to know about a file; without one of them it raises.
  REQUIRED_KEYS = %i[filename byte_size checksum].freeze

  included do
    before_action :require_signed_in_user
    before_action :refuse_while_previewing
    before_action :refuse_incomplete
    before_action :limit_byte_size
  end

  private

  def require_signed_in_user
    head :unauthorized unless signed_in_user?
  end

  # Same rules as ApplicationHelper#signed_in? (session user checked against
  # token_version / deactivated_at, or a Bearer JWT), through the shared lib/ validators.
  # The helper is deliberately not included: it is a reloadable app/ module and would be
  # pinned into this non-reloadable engine controller (see the initializer).
  def signed_in_user?
    session_user? || JwtAuthenticator.user_for(request.headers["Authorization"]).present?
  end

  def session_user?
    session_user.present?
  end

  # The valid cookie-session user, or nil (looked up once per request).
  def session_user
    return @session_user if defined?(@session_user)
    return @session_user = nil if session[:user_id].blank?

    user = User.find_by(id: session[:user_id])
    @session_user = (user if SessionAuthenticator.valid_for?(session, user))
  end

  # An upload is a change: refused while an admin previews another role, as ReadOnlyWhilePreviewing
  # refuses the app's own forms (this controller is not an ApplicationController). RolePreview is looked up
  # at call time, so this non-reloadable module holds no reloadable constant.
  def refuse_while_previewing
    return unless RolePreview.active?(session)

    previewed_role = RolePreview.apply(session, session_user)&.previewed_role
    return unless previewed_role

    message = I18n.with_locale(upload_locale) { RolePreview.read_only_message(previewed_role) }
    render json: { error: message }, status: :forbidden
  end

  # The language of the pages (RequestLocale, which this engine controller does not include): the
  # session's choice, else the signed-in user's saved language, else the default.
  def upload_locale
    available = I18n.available_locales.map(&:to_s)
    [session[:locale], session_user&.locale].find { |locale| available.include?(locale.to_s) } || I18n.default_locale
  end

  # A request with no blob at all is left to the stock action, which answers 400.
  def refuse_incomplete
    blob = params[:blob]
    return if blob.blank?

    complete = blob.is_a?(ActionController::Parameters) && REQUIRED_KEYS.none? { |key| blob[key].nil? }
    head :unprocessable_content unless complete
  end

  def limit_byte_size
    return if params[:blob].blank?

    byte_size = Integer(params[:blob][:byte_size].to_s, 10)
    head :content_too_large if byte_size > MAX_BYTE_SIZE
  rescue ArgumentError, TypeError
    # ActiveRecord would still cast "5000000000.0" or " 5000000000", so do not let it through
    head :unprocessable_content
  end
end
