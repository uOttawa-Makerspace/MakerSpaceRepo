# frozen_string_literal: true

module IntegrationHealth
  # One scheduled task of config/recurring.yml: whether the Solid Queue scheduler enqueued its runs on time and whether
  # the last one failed. The scheduler records each run it enqueues (SolidQueue::RecurringExecution, at the time the
  # run was due); the record goes when its finished job is cleared, a day (SolidQueue.clear_finished_jobs_after) after
  # it finished. So a run due within that day is known, and an older one is known only while its job has not finished
  # (it failed, or it waits).
  #
  # Red: two or more runs due more than GRACE ago were not enqueued (the scheduler is not running), or the last run of
  # the day failed. Amber: one run due more than GRACE ago was not enqueued (a restart during a deploy skips a run).
  # A task with no run within the day (a weekly task) is green: an older failed run still shows in Failed jobs.
  class RecurringTask
    include Check

    REASONS = %i[missed_runs missed_run last_run_failed no_recent_run ran].freeze
    GRACE = 10.minutes

    # The tasks the scheduler runs in `env`, read the way Solid Queue reads the file.
    def self.all(path: Rails.root.join("config/recurring.yml"), env: Rails.env)
      tasks = ActiveSupport::ConfigurationFile.parse(path).deep_symbolize_keys.fetch(env.to_sym, {})
      tasks.filter_map do |key, options|
        next unless options&.key?(:schedule)

        new(SolidQueue::RecurringTask.from_configuration(key, **options))
      end
    end

    # The task called `key` that the scheduler runs in this environment, or nil.
    def self.named(key, **options) = all(**options).find { |task| task.title == key }

    def initialize(task)
      @task = task
    end

    def i18n_key = :recurring_task

    def title = @task.key

    def status
      return IntegrationHealth.failing(:missed_runs) if missed > 1
      return IntegrationHealth.warning(:missed_run) if missed == 1
      return IntegrationHealth.failing(:last_run_failed) if last_run_failed?
      return IntegrationHealth.ok(:no_recent_run) unless recent_run_at

      IntegrationHealth.ok(:ran)
    end

    def facts
      { schedule: @task.schedule, last_run: last_run_at, next_run: next_run }
    end

    # When the scheduler next runs it.
    def next_run = @task.next_time

    private

    def executions = SolidQueue::RecurringExecution.where(task_key: @task.key)

    def last_run_at
      return @last_run_at if defined?(@last_run_at)

      @last_run_at = executions.maximum(:run_at)
    end

    def kept_since = SolidQueue.clear_finished_jobs_after.ago

    def recent_run_at = (last_run_at if last_run_at && last_run_at > kept_since)

    # The runs due after the newest one recorded (or, with none kept, after the start of the kept day) that are more
    # than GRACE late: 0, 1, or 2 for two or more.
    def missed
      @missed ||= begin
        first = @task.next_time_after([last_run_at, kept_since].compact.max)
        [first, @task.next_time_after(first)].count { |due| due < GRACE.ago }
      end
    end

    def last_run_failed?
      return false unless recent_run_at

      SolidQueue::FailedExecution.exists?(job_id: executions.where(run_at: recent_run_at).select(:job_id))
    end
  end
end
