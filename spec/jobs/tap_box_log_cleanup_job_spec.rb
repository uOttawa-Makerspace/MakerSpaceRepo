# frozen_string_literal: true

require "rails_helper"

RSpec.describe TapBoxLogCleanupJob, type: :job do
  include ActiveSupport::Testing::TimeHelpers

  around { |example| freeze_time { example.run } }

  def log(message, age:)
    TapBoxLog.create!(event_type: TapBoxLog::INFO, message: message, created_at: age.ago)
  end

  it "deletes the log rows older than 30 days and keeps the rest" do
    stale = log("stale", age: 31.days)
    kept = log("kept", age: 29.days)

    described_class.perform_now

    expect(TapBoxLog.where(id: [stale.id, kept.id]).pluck(:id)).to eq([kept.id])
  end

  it_behaves_like "a job that is safe to run twice" do
    before do
      log("stale", age: 31.days)
      log("kept", age: 29.days)
    end

    let(:run_job) { -> { described_class.perform_now } }
    let(:stored_state) { -> { SafeToRunTwice.table(TapBoxLog) } }
  end
end
