# frozen_string_literal: true

require "rails_helper"

RSpec.describe IntegrationHealth::Workers, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  # The queue tables are built in the example's transaction (see spec/jobs/failed_job_cleanup_job_spec.rb).
  before do
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    travel_to(Time.zone.parse("2026-11-18 12:00"))
  end

  def check = described_class.new(queue_adapter: "solid_queue")

  def process(kind, last_heartbeat_at)
    SolidQueue::Process.create!(kind:, last_heartbeat_at:, pid: 1, hostname: "worker",
                                name: "#{kind}-#{SecureRandom.hex(3)}")
  end

  it "is not configured when jobs do not run on Solid Queue" do
    expect(described_class.new(queue_adapter: "async").status).to eq(IntegrationHealth.off(:not_solid_queue))
  end

  it "fails while a kind of process has no recent heartbeat" do
    process("Worker", 1.minute.ago)
    process("Dispatcher", 1.minute.ago)
    process("Scheduler", SolidQueue.process_alive_threshold.ago - 1.second)

    expect(check.status).to eq(IntegrationHealth.failing(:not_running))
  end

  it "fails with no processes at all" do
    expect(check.status).to eq(IntegrationHealth.failing(:not_running))
  end

  it "works while every kind has a recent heartbeat, and reads the newest of each" do
    process("Worker", 10.minutes.ago)
    process("Worker", 30.seconds.ago)
    process("Dispatcher", 1.minute.ago)
    process("Scheduler", 2.minutes.ago)

    expect(check.status).to eq(IntegrationHealth.ok(:running))
    expect(check.facts).to eq(last_heartbeat_worker: 30.seconds.ago, last_heartbeat_dispatcher: 1.minute.ago,
                              last_heartbeat_scheduler: 2.minutes.ago)
  end
end
