# frozen_string_literal: true

# Sends the expiry notice of one locker rental (LockerRental#send_expiry_notice!), queued by the daily
# locker_expiry_notices task (LockerRental.notify_expired_rentals!). The claim of the rental and the mail happen
# in this job, in one transaction, so the notice is recorded only when the mail was sent. Transient mail failures are
# retried after the same waits as ApplicationMailDeliveryJob; any other error fails the job and is listed in the queue
# dashboard, with the claim released so the next run queues the rental again.
class LockerExpiryNoticeJob < ApplicationJob
  queue_as :default

  retry_on(*ApplicationMailDeliveryJob::TRANSIENT_ERRORS,
           wait: ->(executions) { ApplicationMailDeliveryJob::RETRY_WAITS.fetch(executions - 1) },
           attempts: ApplicationMailDeliveryJob::RETRY_WAITS.size + 1)

  discard_on ActiveJob::DeserializationError do |job, error|
    Rails.logger.warn("Discarded #{job.class.name} #{job.job_id}: #{error.message}")
  end

  def perform(locker_rental)
    locker_rental.send_expiry_notice!
  end
end
