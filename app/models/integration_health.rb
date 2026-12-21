# frozen_string_literal: true

# The checks behind the admin "Integrations health" page: for each outside service and background duty, whether this
# environment has it set up and whether it is working, read from the app's own tables and configuration only. No
# check calls an outside service.
#
# Every check (see Check) answers:
# * title: what the page calls it;
# * status: a Status, its level and the reason for it, one of the check's REASONS;
# * facts: an ordered hash of what the check read (times, counts, true/false for a setting that is set or missing,
#   never a secret value);
# * i18n_key: where its title and its one-line hint per reason are translated (integration_health.<key>.*).
#
# The thresholds of a check (what is amber, what is red) live in its own class or in the scopes it calls.
module IntegrationHealth
  # ok (green), warning (amber), failing (red), off (grey: this environment has not set the service up).
  LEVELS = %i[ok warning failing off].freeze
  # The reasons whose hint sends the admin to the jobs dashboard (/solid_queue); the page links it beside the hint.
  DASHBOARD_REASONS = %i[recent_failures older_failures failed_mail last_run_failed no_channel channel_expiring].freeze

  Status = Data.define(:level, :reason)

  # The checks of the page, by section, in page order.
  def self.sections
    { services: [ShopifyOrders.new, HelpFiling.new, CalendarChannel.new, DesignDaySheet.new, MailDelivery.new],
      background: [Workers.new, FailedJobs.new],
      tasks: RecurringTask.all }
  end

  def self.ok(reason) = Status.new(level: :ok, reason: reason)
  def self.warning(reason) = Status.new(level: :warning, reason: reason)
  def self.failing(reason) = Status.new(level: :failing, reason: reason)
  def self.off(reason) = Status.new(level: :off, reason: reason)
end
