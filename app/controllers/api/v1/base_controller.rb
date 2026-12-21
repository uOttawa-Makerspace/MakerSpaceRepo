# frozen_string_literal: true

require Rails.root.join("lib/jwt_authenticator")

module Api
  module V1
    # Base of every /api/v1 controller. ActionController::API: no cookies, no
    # flash, no CSRF protection (those modules are not included), and the session
    # is switched off below, so a response can never carry a Set-Cookie header.
    # Auth is `Authorization: Bearer <access JWT>` only (ApiAccessToken ->
    # AuthEligibility: deleted, deactivated (deactivated_at) and stale-version users are refused). The
    # session is never read or written.
    #
    # Errors are always `{error: {code:, message:, fields?:}}` with a real status:
    # 400 bad_request, 406 not_acceptable, 401 unauthenticated, 403 forbidden / space_not_assigned, 404 not_found,
    # 422 validation_failed / parameter_missing, 423 account_locked, 429 rate_limited,
    # 500 internal_error (see json_internal_errors), 503 sheet_unavailable (GET /api/v1/design_day/sheet).
    # Every error also carries `reference`: the first 8 characters of the request id (X-Request-Id),
    # which finds the request in the logs and in Airbrake.
    class BaseController < ActionController::API
      include RateLimitStore
      include ErrorReporting
      include Authorization
      require_authorization
      # Unhandled errors answer with a JSON 500 (and are reported) everywhere except
      # test, where they must stay visible to specs. A request spec turns it on with
      # `Api::V1::BaseController.json_internal_errors = true`. Declared first: the
      # handlers declared later (below) win for their own classes.
      class_attribute :json_internal_errors, default: !Rails.env.test?
      rescue_from StandardError do |e|
        raise e unless json_internal_errors

        report_unexpected(e, source: "api_v1")
        render_error(:internal_error, "Something went wrong", status: :internal_server_error)
      end

      before_action :disable_session
      before_action :no_store
      # Parse the body up front so malformed JSON is a rescued 400 even for actions that never read params.
      before_action { request.request_parameters }

      rescue_from ActiveRecord::RecordNotFound do |_e|
        render_error(:not_found, "Not found", status: :not_found)
      end
      rescue_from ActionController::ParameterMissing do |e|
        render_error(:parameter_missing, "Missing parameter: #{e.param}", status: :unprocessable_content,
                     fields: { e.param => ["is required"] })
      end
      rescue_from ActiveRecord::RecordInvalid do |e|
        render_validation_errors(e.record)
      end
      rescue_from ActionController::BadRequest, ActionDispatch::Http::Parameters::ParseError,
                  ActionDispatch::Http::MimeNegotiation::InvalidType do |_e|
        render_error(:bad_request, "Malformed request", status: :bad_request)
      end
      rescue_from ActionController::UnknownFormat do |_e|
        render_error(:not_acceptable, "Not acceptable", status: :not_acceptable)
      end
      # (No handlers for MethodNotAllowed / UnknownHttpMethod / RoutingError: they are
      # raised by the router or middleware, before any controller runs. Unknown paths
      # reach #route_not_found through the catch-all route; an unknown HTTP verb gets
      # Rails' default response.)

      skip_authorization only: :route_not_found, reason: "Public: answers 404 for every unknown path"

      # Unknown /api/v1 paths (the catch-all route at the end of the namespace).
      def route_not_found
        render_error(:not_found, "Not found", status: :not_found)
      end

      # The token's user if this request already looked it up, else nil. Never looks it up (no query). Error
      # reporting reads it (RecordedError). No route leads here.
      def loaded_user
        @current_user
      end

      private

      def current_user
        return @current_user if defined?(@current_user)

        @current_user = ApiAccessToken.user_for(request.headers["Authorization"])
      end

      def signed_in?
        current_user.present?
      end

      def authenticate!
        if signed_in?
          record_authorization!(:authenticated)
          return
        end

        response.set_header("WWW-Authenticate", 'Bearer realm="makerepo"')
        render_error(:unauthenticated, "Authentication required", status: :unauthorized)
      end

      def require_staff!
        authenticate!
        return if performed?

        if current_user.staff?
          record_authorization!(:staff)
        else
          authorization_denied
        end
      end

      def require_admin!
        authenticate!
        return if performed?

        if current_user.admin?
          record_authorization!(:admin)
        else
          authorization_denied
        end
      end

      def authorization_denied
        render_error(:forbidden, "Not allowed", status: :forbidden)
      end

      # Staff work only in the spaces User#can_work_in? allows (admins in any); the same rule as the staff dashboard.
      # Renders the 403 and answers true when the space is refused; a missing space is left to the caller.
      def refuse_unworkable_space(space)
        return false if space.nil? || current_user.can_work_in?(space)

        render_error(:space_not_assigned, "You are not assigned to that space", status: :forbidden)
        true
      end

      def render_error(code, message, status:, fields: nil, **extra)
        body = { code: code.to_s, message: message }
        body[:fields] = fields if fields
        render json: { error: body.merge(extra, reference: error_reference) }, status: status
      end

      def render_validation_errors(record)
        render_error(:validation_failed, "Validation failed", status: :unprocessable_content,
                     fields: record.errors.to_hash)
      end

      def rate_limited
        render_error(:rate_limited, "Too many requests", status: :too_many_requests)
      end

      def disable_session
        request.session_options[:skip] = true
      end

      def no_store
        response.set_header("Cache-Control", "no-store")
      end
    end
  end
end
