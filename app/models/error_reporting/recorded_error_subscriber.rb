# frozen_string_literal: true

module ErrorReporting
  # Keeps a RecordedError for each unexpected error a user was shown a reference code for, so an admin can look the
  # reference up in the app. Those are the reports of a request's controller that carry a reference
  # (ErrorReporting#report_unexpected: flash messages, the /api/v1 JSON 500) and the request's unhandled error
  # (ErrorReporting::UNHANDLED_REQUEST_SOURCE; the error page shows its reference). Reports without a request (jobs,
  # models) are not recorded: no user was shown a reference for them. Subscribed in
  # config/initializers/error_reporting.rb.
  #
  # The controller is the one Rails puts in the error context; ErrorsController keeps the failed request's there.
  # Never raises, and never reports its own failure (so it cannot record recursively): it logs a warning.
  # RecordedError.record! decides what is written and how.
  class RecordedErrorSubscriber
    def report(error, handled:, context:, source: nil, **)
      controller = context[:controller]
      return unless controller.respond_to?(:request) && shown_with_reference?(handled, context, source)

      RecordedError.record!(error, controller: controller, handled: handled)
    rescue StandardError => e
      Rails.logger.warn("#{self.class.name} failed: #{e.class}: #{e.message}")
    end

    private

    def shown_with_reference?(handled, context, source)
      handled ? context[:reference].present? : source.to_s == ErrorReporting::UNHANDLED_REQUEST_SOURCE
    end
  end
end
