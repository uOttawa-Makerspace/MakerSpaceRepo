# frozen_string_literal: true

module IntegrationHealth
  # GitHub help filing: help requests (Help) are filed as GitHub issues and mailed by HelpFilingJob, and queued again
  # by HelpFilingSweepJob until they are done or given up.
  #
  # Not configured: the GitHub app credentials are not set (GithubIssuesService.configured?).
  # Red: a request sent in the last GIVEN_UP_WINDOW was given up (Help.given_up).
  # Amber: a request is still being queued again (Help.retrying).
  class HelpFiling
    include Check

    REASONS = %i[credentials_missing given_up retrying filing].freeze
    # Given-up requests older than this are left to history; nothing clears them.
    GIVEN_UP_WINDOW = 30.days

    def initialize(configured: GithubIssuesService.configured?)
      @configured = configured
    end

    def i18n_key = :help_filing

    def status
      return IntegrationHealth.off(:credentials_missing) unless @configured
      return IntegrationHealth.failing(:given_up) if given_up.exists?
      return IntegrationHealth.warning(:retrying) if Help.retrying.exists?

      IntegrationHealth.ok(:filing)
    end

    def facts
      { credentials: @configured, last_filed: Help.maximum(:filed_at), unfinished: Help.unfinished.count,
        oldest_unfinished: Help.unfinished.minimum(:created_at), given_up: given_up.count }
    end

    private

    def given_up = Help.given_up(since: GIVEN_UP_WINDOW.ago)
  end
end
