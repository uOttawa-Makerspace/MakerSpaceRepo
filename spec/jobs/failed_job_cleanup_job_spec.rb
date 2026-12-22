# frozen_string_literal: true

require "rails_helper"

RSpec.describe FailedJobCleanupJob do
  include ActiveSupport::Testing::TimeHelpers

  # The queue tables live in the queue database, which the test environment does not connect to; build them in the
  # example's transaction (Postgres rolls the DDL back with it).
  # The schema is loaded before the clock is frozen: loading it checks that no migration is dated in the future.
  before do
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    queue_models.each(&:reset_column_information)
    allow(Rails.logger).to receive(:info)
    travel_to(now)
  end

  after do
    travel_back
    queue_models.each(&:reset_column_information)
  end

  let(:queue_models) do
    [SolidQueue::Job, SolidQueue::FailedExecution, SolidQueue::ReadyExecution, SolidQueue::ClaimedExecution,
     SolidQueue::RecurringExecution]
  end
  let(:now) { Time.zone.parse("2026-11-16 03:45") }

  def failed_job(class_name, failed_at)
    # Inserted directly: creating a job through the model would also queue it for execution
    arguments = { "arguments" => [], "executions" => 1 }
    id = SolidQueue::Job.insert_all!([{ class_name: class_name, queue_name: "default", arguments: arguments }]).first["id"]
    SolidQueue::FailedExecution.create!(job_id: id, error: { exception_class: "RuntimeError", message: "boom" },
                                        created_at: failed_at)
    id
  end

  it "removes the jobs that failed more than 30 days ago, with their failed executions" do
    old_ids = [failed_job("CardTapJob", now - 31.days), failed_job("HelpFilingJob", now - 90.days)]

    described_class.perform_now

    expect(SolidQueue::Job.where(id: old_ids)).to be_empty
    expect(SolidQueue::FailedExecution.where(job_id: old_ids)).to be_empty
  end

  it "keeps the jobs that failed within the last 30 days" do
    young_ids = [failed_job("CardTapJob", now - 29.days), failed_job("CardTapJob", now - 30.days + 1.minute)]
    failed_job("CardTapJob", now - 30.days - 1.minute)

    described_class.perform_now

    expect(SolidQueue::Job.pluck(:id)).to match_array(young_ids)
    expect(SolidQueue::FailedExecution.pluck(:job_id)).to match_array(young_ids)
  end

  it "leaves jobs that have not failed alone" do
    pending_id = SolidQueue::Job.insert_all!([{ class_name: "CardTapJob", queue_name: "default", arguments: "{}",
                                                created_at: now - 60.days, updated_at: now - 60.days }]).first["id"]

    described_class.perform_now

    expect(SolidQueue::Job.pluck(:id)).to eq([pending_id])
  end

  it "logs one line per job class with how many it removed" do
    2.times { failed_job("CardTapJob", now - 40.days) }
    failed_job("HelpFilingJob", now - 40.days)
    failed_job("MembershipCheckJob", now - 1.day)

    described_class.perform_now

    expect(Rails.logger).to have_received(:info)
      .with("[FailedJobCleanupJob] Removed 2 CardTapJob failed more than 30 days ago").once
    expect(Rails.logger).to have_received(:info)
      .with("[FailedJobCleanupJob] Removed 1 HelpFilingJob failed more than 30 days ago").once
    expect(Rails.logger).not_to have_received(:info).with(/MembershipCheckJob/)
  end

  it "works through more failures than one batch holds" do
    stub_const("#{described_class}::BATCH_SIZE", 2)
    5.times { failed_job("CardTapJob", now - 40.days) }

    described_class.perform_now

    expect(SolidQueue::Job.count).to eq(0)
    expect(Rails.logger).to have_received(:info)
      .with("[FailedJobCleanupJob] Removed 5 CardTapJob failed more than 30 days ago")
  end

  it "leaves a job alone that was retried after the run picked up its batch" do
    discarded_id = failed_job("HelpFilingJob", now - 40.days)
    retried_id = failed_job("CardTapJob", now - 40.days)
    # Someone retries the second job from the dashboard while the run is discarding the first one.
    retry_once = ->(*) { SolidQueue::FailedExecution.find_by(job_id: retried_id)&.retry }
    ActiveSupport::Notifications.subscribed(retry_once, "discard.solid_queue") { described_class.perform_now }

    expect(SolidQueue::Job.pluck(:id)).to eq([retried_id])
    expect(SolidQueue::ReadyExecution.pluck(:job_id)).to eq([retried_id])
    expect(SolidQueue::Job.where(id: discarded_id)).to be_empty
    expect(Rails.logger).not_to have_received(:info).with(/CardTapJob/)
  end

  it "changes nothing and logs nothing on a second run" do
    failed_job("CardTapJob", now - 40.days)
    young_id = failed_job("CardTapJob", now - 2.days)
    described_class.perform_now
    expect(Rails.logger).not_to receive(:info).with(/FailedJobCleanupJob/)

    expect { described_class.perform_now }.not_to(change { [SolidQueue::Job.pluck(:id), SolidQueue::FailedExecution.count] })
    expect(SolidQueue::Job.pluck(:id)).to eq([young_id])
  end


  describe "run twice" do
    it_behaves_like "a job that is safe to run twice" do
      before do
        failed_job("CardTapJob", now - 40.days)
        failed_job("CardTapJob", now - 2.days)
      end

      let(:run_job) { -> { described_class.perform_now } }
      let(:stored_state) { -> { SafeToRunTwice.table(SolidQueue::Job, SolidQueue::FailedExecution) } }
    end
  end
end
