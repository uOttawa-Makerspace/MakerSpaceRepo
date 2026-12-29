# frozen_string_literal: true

require "rails_helper"

RSpec.describe IntegrationHealth::HelpFiling, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  before { travel_to(Time.zone.parse("2026-11-18 12:00")) }

  def check(configured: true) = described_class.new(configured:)

  # Inserted directly: saving through the model validates the rich-text comments the check never reads.
  def help(**attributes)
    defaults = { name: "Sender", email: "sender@example.com", subject: "Something broke", source: Help::HELP_PAGE,
                 created_at: Time.current, updated_at: Time.current }
    Help.insert_all!([defaults.merge(attributes)]).first["id"]
  end

  it "is not configured without the GitHub app credentials" do
    expect(check(configured: false).status).to eq(IntegrationHealth.off(:credentials_missing))
    expect(check(configured: false).facts).to include(credentials: false)
  end

  it "fails while a request sent within the window was given up" do
    help(resends: Help::MAX_RESENDS + 1, created_at: 2.days.ago)

    expect(check.status).to eq(IntegrationHealth.failing(:given_up))
  end

  it "leaves a request given up before the window to history" do
    help(resends: Help::MAX_RESENDS + 1, created_at: described_class::GIVEN_UP_WINDOW.ago - 1.day)

    expect(check.status).to eq(IntegrationHealth.ok(:filing))
  end

  it "needs a look while a request is unfinished past the resend delay" do
    help(resends: 1, created_at: 1.hour.ago, updated_at: Help::RESEND_AFTER.ago - 1.minute)

    expect(check.status).to eq(IntegrationHealth.warning(:retrying))
  end

  it "works when requests are filed, and a request just sent is normal" do
    help(filed_at: 1.hour.ago, mailed_at: 1.hour.ago, created_at: 1.hour.ago)
    help(created_at: 1.minute.ago)

    expect(check.status).to eq(IntegrationHealth.ok(:filing))
  end

  it "reads the last filing, the unfinished requests and the given-up ones" do
    help(filed_at: 3.hours.ago, mailed_at: 3.hours.ago)
    help(resends: Help::MAX_RESENDS + 1, created_at: 2.days.ago)
    help(created_at: 1.minute.ago)
    help(source: nil, created_at: 5.days.ago)

    expect(check.facts).to eq(credentials: true, last_filed: 3.hours.ago, unfinished: 2,
                              oldest_unfinished: 2.days.ago, given_up: 1)
  end
end
