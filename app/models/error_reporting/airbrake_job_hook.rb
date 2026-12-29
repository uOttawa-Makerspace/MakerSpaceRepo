# frozen_string_literal: true

module ErrorReporting
  # Airbrake's Active Job hook is a rescue_from(Exception) on every job, so it sends the error of a job that no handler
  # declared after it takes: not a mail job's (ActionMailer::MailDeliveryJob rescues its errors itself) and not one
  # whose retries are used up (retry_on raises it again). Prepended to the hook
  # (config/initializers/error_reporting.rb), this marks the errors it did send, so the subscriber leaves those out.
  module AirbrakeJobHook
    SENT = :@sent_by_airbrake_job_hook

    def self.sent?(error) = error.instance_variable_get(SENT)

    def notify_airbrake(error, job)
      error.instance_variable_set(SENT, true)
      super
    end
  end
end
