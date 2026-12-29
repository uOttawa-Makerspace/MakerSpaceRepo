# frozen_string_literal: true

# Registers a fresh channel when no channel stays live beyond the lead time. The daily recurring task
# google_calendar_webhook (config/recurring.yml) runs the same GoogleCalendar::WebhookRegistrar.renew!; this is
# its on-demand form.
class RenewGoogleCalendarWebhooksJob < ApplicationJob
  queue_as :default

  def perform
    GoogleCalendar::WebhookRegistrar.renew!
  end
end
