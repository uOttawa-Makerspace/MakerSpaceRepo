# frozen_string_literal: true

# Deletes the recorded errors older than RecordedError::RETENTION (config/recurring.yml). Safe to run twice.
class RecordedErrorCleanupJob < ApplicationJob
  queue_as :default

  def perform
    count = RecordedError.purge_old!
    Rails.logger.info("[RecordedErrorCleanupJob] Purged #{count} recorded errors")
  end
end
