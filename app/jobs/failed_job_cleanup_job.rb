# frozen_string_literal: true

# Nightly (config/recurring.yml): discards the failed background jobs that failed more than 30 days ago, the way
# the queue dashboard's discard does (the job and its failed execution go), in batches. Logs one line per job class
# with how many were removed. Failures younger than 30 days stay for someone to retry or discard, and a second run
# finds nothing left to remove.
class FailedJobCleanupJob < ApplicationJob
  queue_as :default

  KEEP_FOR = 30.days
  BATCH_SIZE = 500

  def perform
    removed = Hash.new(0)
    expired_failures.in_batches(of: BATCH_SIZE) do |batch|
      SolidQueue::Job.where(id: batch.select(:job_id)).find_each do |job|
        job.discard
        removed[job.class_name] += 1
      end
    end
    removed.sort.each do |class_name, count|
      Rails.logger.info("[FailedJobCleanupJob] Removed #{count} #{class_name} failed more than 30 days ago")
    end
  end

  private

  def expired_failures
    SolidQueue::FailedExecution.where(created_at: ...KEEP_FOR.ago)
  end
end
