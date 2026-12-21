# frozen_string_literal: true

require "rails_helper"

RSpec.describe IntegrationHealth::FailedJobs, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  # The queue tables are built in the example's transaction (see spec/jobs/failed_job_cleanup_job_spec.rb).
  before do
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    travel_to(Time.zone.parse("2026-11-18 12:00"))
  end

  def failed_job(created_at)
    id = SolidQueue::Job.insert_all!([{ class_name: "CardTapJob", queue_name: "default", arguments: "{}" }]).first["id"]
    SolidQueue::FailedExecution.create!(job_id: id, error: { exception_class: "RuntimeError" }, created_at:)
  end

  it "works with no failed jobs" do
    expect(described_class.new.status).to eq(IntegrationHealth.ok(:none))
    expect(described_class.new.facts).to eq(failed_jobs: 0, newest_failure: nil)
  end

  it "fails when a job failed within the last day" do
    failed_job(5.days.ago)
    failed_job(described_class::RECENT.ago + 1.minute)

    expect(described_class.new.status).to eq(IntegrationHealth.failing(:recent_failures))
  end

  it "needs a look when only older failures are left, and reads the count and the newest" do
    failed_job(5.days.ago)
    failed_job(described_class::RECENT.ago - 1.minute)

    expect(described_class.new.status).to eq(IntegrationHealth.warning(:older_failures))
    expect(described_class.new.facts).to eq(failed_jobs: 2, newest_failure: described_class::RECENT.ago - 1.minute)
  end
end
