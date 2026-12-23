# frozen_string_literal: true

# Delivers every mail queued with deliver_later.
#
# * A mail whose record was deleted before the job ran (for example a chat message removed right after it was
#   sent) has nothing left to say, so the job is dropped and logged. Any other failure to load the arguments fails
#   the job, so it is listed as a failed execution and can be run again.
# * A network failure or a temporary SMTP refusal (a 4xx reply: server busy, try again later) is retried after the
#   waits in RETRY_WAITS (30 seconds, 2 minutes, 10 minutes, 30 minutes, 1 hour, 2 hours: 7 runs in all, about
#   4 hours), exactly as listed, with no random jitter. If the last run fails too, the error fails the job as
#   usual, so it is listed as a failed execution in the queue dashboard. A job waiting for a retry is a scheduled
#   execution due in the future.
# * Any other error, including a permanent SMTP refusal (a 5xx reply, a rejected login, a malformed command),
#   fails the job as usual after one run: it is not retried, and it is listed as a failed execution in the queue
#   dashboard, so a refused mail is never dropped silently.
class ApplicationMailDeliveryJob < ActionMailer::MailDeliveryJob
  # A job whose record no longer exists. Active Job raises DeserializationError for every failure to load the
  # arguments, so only the cause tells this from a database that cannot be reached.
  module RecordGone
    def self.===(error)
      error.is_a?(ActiveJob::DeserializationError) && error.cause.is_a?(ActiveRecord::RecordNotFound)
    end
  end

  RETRY_WAITS = [30.seconds, 2.minutes, 10.minutes, 30.minutes, 1.hour, 2.hours].freeze

  TRANSIENT_ERRORS = [
    Net::SMTPServerBusy,
    Timeout::Error, # also Net::OpenTimeout and Net::ReadTimeout
    SocketError, EOFError, OpenSSL::SSL::SSLError,
    Errno::ECONNRESET, Errno::ECONNREFUSED, Errno::ETIMEDOUT, Errno::EHOSTUNREACH, Errno::EPIPE
  ].freeze

  # The arguments hold addresses and what people wrote, so they are not written to the log or the structured events.
  # The mailer and action are, beside the job id that the other lines about the job carry.
  self.log_arguments = false
  after_enqueue :log_mail_name
  before_perform :log_mail_name

  retry_on(*TRANSIENT_ERRORS, wait: ->(executions) { RETRY_WAITS.fetch(executions - 1) },
                         attempts: RETRY_WAITS.size + 1)

  discard_on RecordGone do |job, error|
    Rails.logger.warn("Discarded #{job.class.name} #{job.job_id}: #{error.message}")
  end

  private

  def log_mail_name
    mailer, action = arguments
    logger.info("#{mailer}##{action} (Job ID: #{job_id})")
  end
end
