# frozen_string_literal: true

module IntegrationHealth
  # Background workers: the Solid Queue processes of the worker container (a worker runs jobs, a dispatcher releases
  # scheduled jobs and retries, a scheduler enqueues the tasks of config/recurring.yml) record a heartbeat every
  # minute in SolidQueue::Process.
  #
  # Not configured: jobs do not run on Solid Queue in this environment (development runs them in the web process).
  # Red: a kind of process has no heartbeat within SolidQueue.process_alive_threshold (five minutes).
  class Workers
    include Check

    REASONS = %i[not_solid_queue not_running running].freeze
    KINDS = %w[Worker Dispatcher Scheduler].freeze

    def initialize(queue_adapter: ActiveJob::Base.queue_adapter_name)
      @queue_adapter = queue_adapter.to_s
    end

    def i18n_key = :workers

    def status
      return IntegrationHealth.off(:not_solid_queue) unless @queue_adapter == "solid_queue"
      return IntegrationHealth.failing(:not_running) unless KINDS.all? { |kind| alive?(kind) }

      IntegrationHealth.ok(:running)
    end

    # The newest heartbeat of each kind, as last_heartbeat_worker and so on.
    def facts
      KINDS.to_h { |kind| [:"last_heartbeat_#{kind.downcase}", heartbeats[kind]] }
    end

    private

    def heartbeats = @heartbeats ||= SolidQueue::Process.group(:kind).maximum(:last_heartbeat_at)

    def alive?(kind)
      heartbeats[kind].present? && heartbeats[kind] > SolidQueue.process_alive_threshold.ago
    end
  end
end
