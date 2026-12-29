# frozen_string_literal: true

module IntegrationHealth
  # Google Calendar: the push channel Google sends calendar changes to (GoogleCalendarChannel) is live and lasts until
  # the next run of its renewal task (RENEWAL_TASK, GoogleCalendar::WebhookRegistrar), and the changes the app sends
  # (GoogleCalendar::PendingChange) reach Google.
  #
  # Not configured: the service account key is not set (GoogleCalendar::ServiceAccount.configured?).
  # Red: no channel is live, or a change was given up (GoogleCalendar::PendingChange.given_up).
  # Amber: a change is being resent, or the live channel expires before the renewal task next runs (or the task is
  # not scheduled in this environment).
  class CalendarChannel
    include Check

    REASONS = %i[credentials_missing no_channel changes_given_up changes_retrying channel_expiring live].freeze
    RENEWAL_TASK = "google_calendar_webhook"

    # `renewal`: the RecurringTask that renews the channel, nil when this environment does not schedule it.
    def initialize(configured: GoogleCalendar::ServiceAccount.configured?, renewal: RecurringTask.named(RENEWAL_TASK))
      @configured = configured
      @renewal = renewal
    end

    def i18n_key = :google_calendar

    def status
      return IntegrationHealth.off(:credentials_missing) unless @configured
      return IntegrationHealth.failing(:no_channel) unless channel
      return IntegrationHealth.failing(:changes_given_up) if changes.given_up.exists?
      return IntegrationHealth.warning(:changes_retrying) if changes.retrying.exists?
      return IntegrationHealth.warning(:channel_expiring) unless lasts_until_renewal?

      IntegrationHealth.ok(:live)
    end

    def facts
      { credentials: @configured, channel_expires: channel&.expires_at, next_renewal: @renewal&.next_run,
        changes_waiting: changes.count, changes_given_up: changes.given_up.count }
    end

    private

    def channel
      return @channel if defined?(@channel)

      @channel = GoogleCalendarChannel.current
    end

    def changes = GoogleCalendar::PendingChange

    def lasts_until_renewal? = @renewal.present? && channel.expires_at >= @renewal.next_run
  end
end
