# frozen_string_literal: true

require "rails_helper"

RSpec.describe IntegrationHealth::RecurringTask, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  # The queue tables are built in the example's transaction (see spec/jobs/failed_job_cleanup_job_spec.rb).
  # A Wednesday at noon in Toronto.
  before do
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    travel_to(Time.zone.parse("2026-11-18 12:00"))
  end

  def task(schedule, key: "sample")
    described_class.new(SolidQueue::RecurringTask.from_configuration(key, command: "nil", schedule:))
  end

  def hourly = task("every hour at minute 12")

  def run(run_at, key: "sample", failed: false)
    id = SolidQueue::Job.insert_all!([{ class_name: "SolidQueue::RecurringJob", queue_name: "default",
                                        arguments: "{}" }]).first["id"]
    SolidQueue::RecurringExecution.create!(job_id: id, task_key: key, run_at:)
    SolidQueue::FailedExecution.create!(job_id: id, error: { exception_class: "RuntimeError" }) if failed
  end

  describe ".all" do
    it "is the tasks the scheduler runs in the environment, read from config/recurring.yml" do
      production = described_class.all(env: "production").map(&:title)
      staging = described_class.all(env: "staging").map(&:title)

      expect(production).to include("dispatch_due_orders", "help_filing_sweep", "cdel_report")
      expect(staging).to include("dispatch_due_orders", "google_calendar_sync")
      expect(staging).not_to include("cdel_report")
      expect(described_class.all(env: "test")).to eq([])
    end

    it "finds one task by its key, or nil when the environment does not schedule it" do
      expect(described_class.named("google_calendar_webhook", env: "production").title).to eq("google_calendar_webhook")
      expect(described_class.named("cdel_report", env: "staging")).to be_nil
      expect(described_class.named("google_calendar_webhook")).to be_nil
    end

    it "skips an entry with no schedule, as Solid Queue does" do
      file = Tempfile.new(["recurring_health", ".yml"])
      file.write({ "production" => { "kept" => { "command" => "nil", "schedule" => "every hour" },
                                     "unscheduled" => { "command" => "nil" }, "empty" => nil } }.to_yaml)
      file.close

      expect(described_class.all(path: Pathname(file.path), env: "production").map(&:title)).to eq(["kept"])
    ensure
      file&.unlink
    end
  end

  it "works when the last run due was started" do
    run(Time.zone.parse("2026-11-18 11:12"))

    expect(hourly.status).to eq(IntegrationHealth.ok(:ran))
  end

  it "works while a run is due less than the grace period ago" do
    travel_to(Time.zone.parse("2026-11-18 12:15"))
    run(Time.zone.parse("2026-11-18 11:12"))

    expect(hourly.status).to eq(IntegrationHealth.ok(:ran))
  end

  it "needs a look when one run due was not started" do
    run(Time.zone.parse("2026-11-18 10:12"))

    expect(hourly.status).to eq(IntegrationHealth.warning(:missed_run))
  end

  it "fails when several runs due were not started" do
    run(Time.zone.parse("2026-11-18 09:12"))

    expect(hourly.status).to eq(IntegrationHealth.failing(:missed_runs))
  end

  it "fails when no run of the kept day was started" do
    expect(hourly.status).to eq(IntegrationHealth.failing(:missed_runs))
  end

  it "fails when the last run failed" do
    run(Time.zone.parse("2026-11-18 10:12"))
    run(Time.zone.parse("2026-11-18 11:12"), failed: true)

    expect(hourly.status).to eq(IntegrationHealth.failing(:last_run_failed))
  end

  it "is not due in the kept day for a weekly task, even with an older failed run left" do
    weekly = task("every sunday at 3am")
    run(Time.zone.parse("2026-11-08 03:00"), failed: true)

    expect(weekly.status).to eq(IntegrationHealth.ok(:no_recent_run))
  end

  it "reads its schedule, its last run recorded and its next run" do
    run(Time.zone.parse("2026-11-18 11:12"))
    run(Time.zone.parse("2026-11-18 11:12"), key: "other")

    expect(hourly.title).to eq("sample")
    expect(hourly.next_run).to eq(Time.zone.parse("2026-11-18 12:12"))
    expect(hourly.facts).to eq(schedule: "every hour at minute 12", last_run: Time.zone.parse("2026-11-18 11:12"),
                               next_run: Time.zone.parse("2026-11-18 12:12"))
  end
end
