# frozen_string_literal: true

require "rails_helper"

RSpec.describe FailedJobCleanupJob do
  include ActiveSupport::Testing::TimeHelpers

  # The queue tables live in the queue database, which the test environment does not connect to; build the ones a
  # discard touches inside the example's transaction (Postgres rolls the DDL back with it).
  before do
    conn = ActiveRecord::Base.connection
    conn.create_table(:solid_queue_jobs) do |t|
      t.string :class_name, null: false
      t.string :queue_name, null: false
      t.text :arguments
      t.string :active_job_id
      t.datetime :finished_at
      t.datetime :scheduled_at
      t.integer :priority, default: 0, null: false
      t.string :concurrency_key
      t.bigint :batch_id
      t.timestamps
    end
    conn.create_table(:solid_queue_failed_executions) do |t|
      t.bigint :job_id, null: false
      t.text :error
      t.datetime :created_at, null: false
    end
    %i[solid_queue_ready_executions solid_queue_claimed_executions solid_queue_recurring_executions].each do |table|
      conn.create_table(table) do |t|
        t.bigint :job_id, null: false
        t.datetime :created_at, null: false
      end
    end
    queue_models.each(&:reset_column_information)
    allow(Rails.logger).to receive(:info)
  end

  after { queue_models.each(&:reset_column_information) }

  around { |example| travel_to(now) { example.run } }

  let(:queue_models) do
    [SolidQueue::Job, SolidQueue::FailedExecution, SolidQueue::ReadyExecution, SolidQueue::ClaimedExecution,
     SolidQueue::RecurringExecution]
  end
  let(:now) { Time.zone.parse("2026-11-16 03:45") }

  def failed_job(class_name, failed_at)
    # Inserted directly: creating a job through the model would also queue it for execution
    id = SolidQueue::Job.insert_all!([{ class_name: class_name, queue_name: "default", arguments: "{}" }]).first["id"]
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

  it "changes nothing and logs nothing on a second run" do
    failed_job("CardTapJob", now - 40.days)
    young_id = failed_job("CardTapJob", now - 2.days)
    described_class.perform_now
    expect(Rails.logger).not_to receive(:info).with(/FailedJobCleanupJob/)

    expect { described_class.perform_now }.not_to(change { [SolidQueue::Job.pluck(:id), SolidQueue::FailedExecution.count] })
    expect(SolidQueue::Job.pluck(:id)).to eq([young_id])
  end
end
