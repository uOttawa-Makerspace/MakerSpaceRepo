# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "shop_orders:reapply", mutant_expression: "ProcessedOrder#reapply!" do
  include ActiveJob::TestHelper

  let!(:order) do
    ProcessedOrder.receive!(provider: "shopify", order_id: 8800, topic: "orders/paid",
                            payload: { "id" => 8800, "tags" => [Membership.draft_order_operating_tag] }).first
  end

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("shop_orders:reapply")
    Rake::Task["shop_orders:reapply"].reenable
  end

  def run(arg) = Rake::Task["shop_orders:reapply"].invoke(arg)

  it "puts a failed order back to received by its provider ref and queues the job" do
    order.update!(status: "failed", attempts: 10, last_error: "ActiveRecord::LockWaitTimeout")
    expect { run("8800") }.to output(/queued again/).to_stdout
    expect(order.reload.status).to eq("received")
    expect(enqueued_jobs.map { |j| j["job_class"] }).to eq(["ApplyProcessedOrderJob"])
  end

  it "finds the order by its row id too" do
    order.update!(status: "failed")
    expect { run(order.id.to_s) }.to output(/queued again/).to_stdout
    expect(order.reload.status).to eq("received")
  end

  %w[received applied].each do |status|
    it "refuses an order that is #{status}" do
      order.update!(status: status)
      expect { run("8800") }.to raise_error(SystemExit).and output(/only failed orders are re-run/).to_stderr
      expect(order.reload.status).to eq(status)
      expect(enqueued_jobs).to be_empty
    end
  end

  it "refuses, reporting the real status, when the order was applied in the meantime" do
    order.update!(status: "failed")
    allow(ProcessedOrder).to receive(:find_by).and_wrap_original do |original, *args, **kw|
      found = original.call(*args, **kw)
      found&.update_columns(status: "applied") # the concurrent run commits after the task read the row
      found
    end
    expect { run("8800") }.to raise_error(SystemExit).and output(/is applied, only failed orders are re-run/).to_stderr
    expect(enqueued_jobs).to be_empty
  end

  it "resets the schedule (attempts, due now, report mark) and hands the order out" do
    order.update!(status: "failed", attempts: 10, reported_at: 1.day.ago, next_attempt_at: 3.days.from_now, leased_until: 1.day.ago)
    run("8800")
    expect(order.reload).to have_attributes(status: "received", attempts: 0, reported_at: nil)
    expect(order.next_attempt_at).to be_within(1.minute).of(Time.current)
    expect(order.leased_until).to be_within(1.minute).of(Time.current + ProcessedOrder::LEASE)
    expect(enqueued_jobs.map { |j| j["job_class"] }).to eq(["ApplyProcessedOrderJob"])
  end

  it "says so when the job cannot be queued; the dispatcher will queue it" do
    order.update!(status: "failed")
    allow(ApplyProcessedOrderJob).to receive(:perform_later).and_return(false)
    expect { run("8800") }.to output(/the dispatcher will queue it/).to_stdout
    expect(order.reload.status).to eq("received")
    expect(order.next_attempt_at).to be <= Time.current
  end

  it "aborts for an unknown order" do
    expect { run("1234567") }.to raise_error(SystemExit).and output(/no stored order/).to_stderr
  end
end

RSpec.describe "shop_orders:refused" do
  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("shop_orders:refused")
    Rake::Task["shop_orders:refused"].reenable
  end

  def run = Rake::Task["shop_orders:refused"].invoke

  def stored(id, **attrs)
    order = ProcessedOrder.receive!(provider: "shopify", order_id: id, topic: "orders/paid", payload: { "id" => id }, name: "##{id}").first
    order.update!(attrs)
    order
  end

  it "lists the applied orders that had a part refused, and no other" do
    refused = stored(9001, status: "applied", applied_at: Time.current, last_error: "refused: membership 5 is revoked, not pending")
    stored(9002, status: "applied", applied_at: Time.current)
    stored(9003, status: "failed", last_error: "refused: not from the applier")
    expect(ProcessedOrder.refused).to eq([refused])
    expect { run }.to output(/9001 \(#9001\) applied .*: refused: membership 5 is revoked, not pending/).to_stdout
  end

  it "says so when there are none" do
    expect { run }.to output(/no refused orders/).to_stdout
  end
end
