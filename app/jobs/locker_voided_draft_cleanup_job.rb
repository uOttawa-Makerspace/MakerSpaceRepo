# frozen_string_literal: true

# Hourly (config/recurring.yml): removes at Shopify the drafts of voided locker checkouts that are still queued for
# removal, and records each outcome on the checkout (LockerRental::VoidedDraftCleanup). A draft found paid is never
# deleted. What is left queued is reported by the cleanup and tried again on the next run, so the job completes.
class LockerVoidedDraftCleanupJob < ApplicationJob
  queue_as :default

  def perform
    report = LockerRental::VoidedDraftCleanup.run
    Rails.logger.info("[LockerVoidedDraftCleanupJob] #{report.counts.map { |k, v| "#{k}: #{v}" }.join(', ').presence || 'nothing queued'}")
  end
end
