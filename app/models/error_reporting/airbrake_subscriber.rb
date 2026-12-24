# frozen_string_literal: true

module ErrorReporting
  # Forwards Rails.error reports to Airbrake. airbrake 13 / airbrake-ruby 6 do not
  # subscribe to the Rails error reporter themselves, so without this every
  # Rails.error.report (rescued-and-reported failures: cable disconnects, upload
  # sniffing, the SAML certificate guard, the /api/v1 500 handler, ...) went
  # nowhere in production. Subscribed in config/initializers/error_reporting.rb.
  #
  # * Does nothing when Airbrake is not configured (no credentials: test, dev).
  # * Never raises: reporting must not turn a handled error into a failure.
  # * Unhandled errors that Airbrake's own integrations already catch are skipped, not
  #   sent twice: ErrorReporting::UNHANDLED_REQUEST_SOURCE (the Executor middleware; Airbrake's Rack
  #   middleware has the error) and "application.active_support" (the Executor.wrap that
  #   runs jobs; Airbrake's ActiveJob rescue_from(Exception) has the error). Reports
  #   from retry_on/discard_on ("application.active_job", report: true) are forwarded:
  #   those handlers run before Airbrake's, so nothing else sends them.
  # * A context carrying request_id and reference (ErrorReporting#report_unexpected) also puts them
  #   on the notice context, where Airbrake shows and searches them.
  # * The running controller or job, which Rails puts in every context, is sent by name, a job with its id.
  # * Values still pass through the Airbrake blocklist (config/initializers/airbrake.rb).
  class AirbrakeSubscriber
    ALREADY_COVERED_SOURCES = [ErrorReporting::UNHANDLED_REQUEST_SOURCE, "application.active_support"].freeze

    def report(error, handled:, severity:, context:, source: nil)
      return unless Airbrake.configured?
      return if !handled && ALREADY_COVERED_SOURCES.include?(source.to_s)

      # The caller's own context[:source] (e.g. "api_v1") is kept; Rails' source goes under :rails_source.
      params = by_name(context.to_h).merge(handled: handled, severity: severity, rails_source: source)
      Airbrake.notify(error, params) do |notice|
        notice[:context].merge!(context.to_h.slice(:request_id, :reference))
      end
    rescue StandardError => e
      Rails.logger.warn("#{self.class.name} failed: #{e.class}: #{e.message}")
    end

    private

    # By name, because the objects hold the whole request or the job's arguments. The job's id finds it in the queue
    # dashboard. A name the caller gives itself is kept.
    def by_name(context)
      controller, job = context.values_at(:controller, :job)
      context = { job_id: job.job_id, **context, job: job.class.name } if job.is_a?(ActiveJob::Base)
      return context unless controller.is_a?(ActionController::Metal)

      { action: controller.action_name, **context, controller: controller.controller_path }
    end
  end
end
