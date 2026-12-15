# frozen_string_literal: true

module Api
  module V1
    # Public cached copy of the Design Day sheet's tabs, for the Design Day app (DesignDay::Sheet). No auth, no
    # cookies. CORS: the Design Day origins only (config/initializers/cors.rb). Contract: doc/api/v1/design_day.md.
    class DesignDaySheetsController < BaseController
      skip_authorization only: :show, reason: "Public by contract: the Design Day app reads it without signing in"
      # Visitors on one campus network share an address, so the bound is high; it stops a runaway client.
      rate_limit to: 600, within: 1.minute, only: :show, scope: "api-design-day-sheet",
                 by: -> { request.remote_ip }, with: :rate_limited

      def show
        sheet = DesignDay::Sheet.current
        return render_error(:not_found, "No Design Day sheet is set", status: :not_found) unless sheet.configured?

        copy = DesignDay::SheetSource.configured? && sheet.copy
        return render_error(:sheet_unavailable, "The Design Day sheet cannot be read right now",
                            status: :service_unavailable) unless copy

        render json: copy
      end
    end
  end
end
