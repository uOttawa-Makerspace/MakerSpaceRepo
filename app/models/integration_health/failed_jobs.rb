# frozen_string_literal: true

module IntegrationHealth
  # Failed jobs: the jobs that failed and were neither retried nor discarded (SolidQueue::FailedExecution). They are
  # reviewed in the jobs dashboard (/solid_queue); FailedJobCleanupJob discards those older than 30 days every night.
  #
  # Red: a job failed within RECENT. Amber: only older failures are left.
  class FailedJobs
    include Check

    REASONS = %i[none recent_failures older_failures].freeze
    RECENT = 1.day

    def i18n_key = :failed_jobs

    def status
      return IntegrationHealth.ok(:none) unless newest
      return IntegrationHealth.failing(:recent_failures) if newest > RECENT.ago

      IntegrationHealth.warning(:older_failures)
    end

    def facts
      { failed_jobs: SolidQueue::FailedExecution.count, newest_failure: newest }
    end

    private

    def newest
      return @newest if defined?(@newest)

      @newest = SolidQueue::FailedExecution.maximum(:created_at)
    end
  end
end
