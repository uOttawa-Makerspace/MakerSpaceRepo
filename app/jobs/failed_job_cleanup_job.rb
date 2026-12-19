# frozen_string_literal: true

# Nightly (config/recurring.yml): discards the failed background jobs that failed more than 30 days ago, the way
# the queue dashboard's discard does (the job and its failed execution go), in batches. Only jobs that are still
# failed are touched. Logs one line per job class with how many were removed. Failures younger than 30 days stay
# for someone to retry or discard, and a second run finds nothing left to remove.
class FailedJobCleanupJob < ApplicationJob
  queue_as :default

  KEEP_FOR = 30.days
  BATCH_SIZE = 500

  def perform
    removed = Hash.new(0)
    expired_failures.in_batches(of: BATCH_SIZE) do |batch|
      batch.pluck(:id).each do |id|
        class_name = discard_failure(id)
        removed[class_name] += 1 if class_name
      end
    end
    removed.sort.each do |class_name, count|
      Rails.logger.info("[FailedJobCleanupJob] Removed #{count} #{class_name} failed more than 30 days ago")
    end
  end

  private

  # Discards through the failed execution itself, under its row lock, and returns the job's class name. A job that
  # was retried since its batch was read has no failed execution any more, so it is left alone (nil).
  def discard_failure(id)
    SolidQueue::FailedExecution.transaction do
      execution = SolidQueue::FailedExecution.lock.find_by(id: id)
      next unless execution

      class_name = execution.job.class_name
      execution.discard
      class_name
    end
  end

  def expired_failures
    SolidQueue::FailedExecution.where(created_at: ...KEEP_FOR.ago)
  end
end
