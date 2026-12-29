# frozen_string_literal: true

require "rails_helper"

RSpec.describe IntegrationHealth::CalendarChannel, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  # A Wednesday at noon in Toronto; the renewal task runs every Sunday at 3am, next on 2026-11-22. A recurring task
  # reads its table's columns when it is built, so the queue tables are built in the example's transaction (see
  # spec/jobs/failed_job_cleanup_job_spec.rb), before the clock is frozen.
  before do
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    travel_to(Time.zone.parse("2026-11-18 12:00"))
  end

  let(:renewal) do
    IntegrationHealth::RecurringTask.new(
      SolidQueue::RecurringTask.from_configuration("google_calendar_webhook", command: "nil",
                                                                             schedule: "every sunday at 3am")
    )
  end
  let(:next_renewal) { Time.zone.parse("2026-11-22 03:00") }

  def check(configured: true, renewal: self.renewal) = described_class.new(configured:, renewal:)

  def channel(expires_at) = GoogleCalendarChannel.create!(channel_id: SecureRandom.uuid, resource_id: "r", expires_at:)

  def change(attempts) = GoogleCalendar::PendingChange.create!(action: "push", event_id: create(:event).id, attempts:)

  it "is not configured without the service account key" do
    expect(check(configured: false).status).to eq(IntegrationHealth.off(:credentials_missing))
  end

  it "fails with no live push channel, even with an expired one" do
    channel(1.minute.ago)

    expect(check.status).to eq(IntegrationHealth.failing(:no_channel))
  end

  it "fails while a change was given up" do
    channel(next_renewal + 1.second)
    change(GoogleCalendar::PendingChange::MAX_RESENDS)

    expect(check.status).to eq(IntegrationHealth.failing(:changes_given_up))
  end

  it "needs a look while a change is being resent" do
    channel(next_renewal + 1.second)
    change(1)

    expect(check.status).to eq(IntegrationHealth.warning(:changes_retrying))
  end

  it "needs a look when the live channel expires before the renewal task next runs" do
    channel(next_renewal - 1.second)

    expect(check.status).to eq(IntegrationHealth.warning(:channel_expiring))
  end

  it "needs a look when this environment does not schedule the renewal task" do
    channel(next_renewal + 1.day)

    expect(check(renewal: nil).status).to eq(IntegrationHealth.warning(:channel_expiring))
  end

  it "works with a channel that lasts until the renewal, as a weekly channel renewed weekly does" do
    channel(next_renewal + 5.seconds)
    change(0)

    expect(check.status).to eq(IntegrationHealth.ok(:live))
  end

  it "reads the live channel's expiry, the next renewal and the waiting and given-up changes" do
    channel(1.day.ago)
    channel(next_renewal + 5.seconds)
    change(0)
    change(GoogleCalendar::PendingChange::MAX_RESENDS)

    expect(check.facts).to eq(credentials: true, channel_expires: next_renewal + 5.seconds, next_renewal: next_renewal,
                              changes_waiting: 2, changes_given_up: 1)
    expect(check(renewal: nil).facts).to include(next_renewal: nil)
  end

  it "finds the renewal task of this environment's schedule by default" do
    expect(described_class.new.facts).to include(next_renewal: nil)
  end
end
