# frozen_string_literal: true

class ApplicationController < ActionController::Base
  include RateLimitStore
  include ErrorReporting
  include Authorization
  include FlashWrite
  include RequestLocale
  include ReadOnlyWhilePreviewing
  rescue_from ActionController::ParameterMissing, with: :parameter_missing
  rescue_from ActiveRecord::RecordNotFound, with: :record_not_found
  rescue_from PostedBlobLookup::Refused, with: :unusable_upload

  # CSRF: every non-GET request must carry the session's token (Rails
  # helpers and Turbo add it; fetch() calls use src/csrf.js). A GET answered
  # with JavaScript is only served to same-origin XHR (the cross-origin JS guard
  # that comes with this check).
  #
  # The one exemption, legacy_json_request?, is for the React apps that still
  # call these HTML-side endpoints with the cookie session (MakerRepoApp's
  # src/utils/HTTPRequests.tsx, until it moves to /api/v1, which is Bearer-only
  # and has no CSRF module). A request qualifies only when its body is
  # declared application/json AND it asks for JSON. A cross-site page cannot
  # send that Content-Type without a CORS preflight, which only the origins in
  # config/initializers/cors.rb pass; a plain HTML form (urlencoded, multipart
  # or text/plain) posting to /foo.json or ?format=json is still checked.
  # Endpoints called by external systems skip the check in their own
  # controller and authenticate the caller themselves (CustomWebhooksController,
  # GoogleCalendarController, RfidController#card_number).
  protect_from_forgery with: :exception
  skip_forgery_protection if: :legacy_json_request?
  rescue_from ActionController::InvalidAuthenticityToken, with: :stale_form

  STALE_FORM_MESSAGE = "Your session changed; please try again."
  include ApplicationHelper
  require "zip"
  include SteadyPaging
  around_action :switch_locale
  before_action :refuse_changes_while_previewing
  before_action :set_last_seen_at,
                if:
                  proc {
                    signed_in? &&
                      (
                        current_user.last_seen_at.nil? ||
                          current_user.last_seen_at < 15.minutes.ago
                      )
                  }
  helper_method :current_order

  def current_order
    session_order = session[:order_id] && Order.find_by(id: session[:order_id])
    if session_order.present? && current_user.id.present? &&
         session_order.user_id == current_user.id &&
         session_order.in_progress?
      return session_order
    end
    session[:order_id] = nil

    current_user.open_cart || Order.new
  end

  private

  def legacy_json_request?
    request.media_type == Mime[:json].to_s && request.format.json?
  end

  # A refused CSRF check is usually a stale tab (signed in or out elsewhere, idle
  # expiry, a new session after sign-in), sometimes a form without a valid token: either way
  # nothing ran. A browser form (HTML, Turbo) is sent back where it came from, or
  # to sign in; XHR, JSON, JS and any other format get a 422 with the message.
  # Only the class is logged, never the submitted token or params.
  def stale_form(exception)
    Rails.logger.warn("CSRF check failed: #{exception.class}")
    respond_to do |format|
      format.html do
        if request.xhr?
          render plain: STALE_FORM_MESSAGE, status: :unprocessable_content
        else
          # 303: fetch() keeps PATCH/PUT/DELETE across a 302, and would replay the refused write.
          alert = with_request_locale { t("errors.generic.stale_form") }
          redirect_to stale_form_target, alert: alert, status: :see_other
        end
      end
      format.json { render json: { error: STALE_FORM_MESSAGE }, status: :unprocessable_content }
      format.any { render plain: STALE_FORM_MESSAGE, status: :unprocessable_content, content_type: "text/plain" }
    end
  end

  # The referring page (same host only), or sign-in when signed out (with the
  # page as back_to). A stale form on the login page itself goes back to the
  # login page with ITS back_to, so the original destination survives and
  # back_to never nests (/login?back_to=/login?back_to=...).
  def stale_form_target
    referer = same_host_referer
    if referer && login_page_path?(referer.path)
      return login_path(back_to: Array(Rack::Utils.parse_query(referer.query)["back_to"]).first.presence)
    end
    return referer&.request_uri || root_path if signed_in?

    login_path(back_to: referer&.request_uri)
  end

  # A path that must stay on this host: browsers read a backslash as a slash and
  # drop tabs, newlines and leading spaces, so such paths can name another host. Rather than imitate the
  # browser's URL parser, refuse any C0 control character or DEL anywhere, and a
  # backslash or a leading "//" (after spaces) in the PATH part, before the first
  # "?" or "#". A backslash in a query or fragment names no host (browsers send it
  # literally), so "/search?q=a\\b" is fine.
  UNSAFE_REDIRECT_PATH = %r{[\x00-\x1F\x7F]|\A *//|\A[^?#]*\\}n
  private_constant :UNSAFE_REDIRECT_PATH

  def unsafe_redirect_path?(path)
    UNSAFE_REDIRECT_PATH.match?(path.to_s.b)
  end

  # The referring page as a URI when it is on this host, else nil. Its request_uri
  # is redirected to, so a protocol-relative path is refused.
  # (URI.parse happens to reject a backslash in the path, but accepts one in the
  # query; the redirect does not rely on that, unsafe_redirect_path? is the rule.)
  def same_host_referer
    referer = URI.parse(request.referer.to_s)
    return unless referer.is_a?(URI::HTTP) && referer.host.present? && referer.host == request.host

    referer unless unsafe_redirect_path?(referer.request_uri)
  rescue URI::InvalidURIError
    nil
  end

  def set_last_seen_at
    current_user.update_attribute(:last_seen_at, Time.current)
    session[:last_seen_at] = Time.current
  end

  SIGN_IN_REQUIRED_MESSAGE = "Please sign in."

  # A guest is sent to sign in. An HTML request is redirected; a script request gets the
  # redirect script (the fetch that evals it, users/tabs/_certifications, ignores the
  # status) and a JSON request a JSON error, both with 401 so a caller can tell nothing ran.
  def signed_in
    return if signed_in?

    respond_to do |format|
      format.html { redirect_to login_path(back_to: login_back_to) }
      format.js { render js: "window.location.href = '#{login_path}'", status: :unauthorized }
      format.json { render json: { error: SIGN_IN_REQUIRED_MESSAGE }, status: :unauthorized }
    end
  end

  # Where to send the user after logging in. Only GET/HEAD URLs can be revisited;
  # a POST/PATCH/DELETE target would 404 as a GET, so for those fall back to the
  # referring page when it is on this host, otherwise nothing.
  def login_back_to
    if request.get? || request.head?
      # On the login page itself the real destination is the one it was given.
      return login_page_path?(request.path) ? safe_back_to : request.fullpath
    end

    # A failed login re-renders the login view at POST /login_authentication.
    return safe_back_to if login_page_path?(request.path)

    referer = same_host_referer
    referer.request_uri if referer && !login_page_path?(referer.path)
  end

  LOGIN_PAGE_PATHS = %w[/login /login_authentication].freeze

  # /login and /login_authentication (POST-only; a failed login renders at that
  # URL) normalised without trailing slash or format extension.
  def login_page_path?(path)
    LOGIN_PAGE_PATHS.include?(path.to_s.downcase.sub(/\.\w+\z/, "").chomp("/"))
  end

  # Same-site paths only: url_from drops foreign hosts, and anything
  # unsafe_redirect_path? refuses (a backslash, a control character, a leading "//")
  # is refused outright.
  def safe_back_to(target = params[:back_to])
    target = target.to_s
    return if unsafe_redirect_path?(target)

    safe = url_from(target)
    safe unless safe && login_page_path?(URI.parse(safe).path)
  rescue URI::InvalidURIError
    nil
  end
  helper_method :login_back_to, :safe_back_to

  def saved_user_locale = (current_user.locale if signed_in?)

  # A form post or call without a required field: the HTML request goes to the home
  # page with a message naming the field, a JSON request gets the same message.
  def parameter_missing(exception)
    with_request_locale do
      message = I18n.t("errors.generic.parameter_missing", param: exception.param)
      respond_to do |format|
        format.html { redirect_to root_path, alert: message }
        format.json { render json: { error: message, reference: error_reference }, status: :bad_request }
      end
    end
  end

  # A posted file id that cannot be attached (PostedBlobLookup). The id is read before anything is saved, or inside
  # the save's transaction, so nothing the form sent is stored and it is sent back to be filled in again.
  def unusable_upload(_exception)
    with_request_locale do
      message = I18n.t("errors.generic.unprocessable")
      respond_to do |format|
        format.html { redirect_back_or_to root_path, alert: message, status: :see_other }
        format.any { render json: { error: message, reference: error_reference }, status: :unprocessable_content }
      end
    end
  end

  # A record that does not exist (a deleted or mistyped id): the translated 404 page,
  # or the JSON error for a JSON request.
  def record_not_found(_exception)
    with_request_locale do
      respond_to do |format|
        format.html { render "errors/not_found", layout: "error", status: :not_found }
        format.json do
          render json: { error: I18n.t("errors.generic.not_found"), reference: error_reference }, status: :not_found
        end
        format.any { head :not_found }
      end
    end
  end

  # Formats a page's own script reads; a refusal answers them with 403 instead of a redirect.
  SCRIPT_FORMATS = %i[json js turbo_stream].freeze

  # A refused request (an admin or staff gate, or authorize!): a page or a file download goes to the app's
  # home (also from a mounted engine such as the queue dashboard) with the no-access message; JSON, scripts,
  # Turbo Streams and a page's own background requests (XMLHttpRequest) get 403.
  def authorization_denied
    return head(:forbidden) unless page_request?

    redirect_to main_app.root_path, alert: t("errors.generic.no_access")
  end

  def page_request?
    !request.xhr? && SCRIPT_FORMATS.exclude?(request.format.symbol)
  end
end
