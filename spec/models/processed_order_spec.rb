# frozen_string_literal: true

require "rails_helper"

RSpec.describe ProcessedOrder,
  mutant_expression: [
    "ProcessedOrder*",
    "ProcessedOrder.receive!",
    "ProcessedOrder.start_run!",
    "ProcessedOrder.record_failure!",
    "ProcessedOrder.report_attempt",
    "ProcessedOrder.report_unrecorded",
    "ProcessedOrder.refusal_note",
    "ProcessedOrder#reapply!",
    "ProcessedOrder.error_summary",
    "ProcessedOrder.backoff",
  ] do
  include ActiveSupport::Testing::TimeHelpers

  def store(order_id = 5001, topic: "orders/paid")
    described_class.receive!(provider: "shopify", order_id: order_id, topic: topic, payload: { "id" => order_id }, name: "#9")
  end

  it "stores a delivery once: the second one returns the stored row and inserts nothing" do
    first, inserted = store
    again, inserted_again = store
    expect([inserted, inserted_again, again.id]).to eq([true, false, first.id])
    expect(first).to have_attributes(status: "received", attempts: 0, last_error: nil, applied_at: nil, order_name: "#9")
  end

  it "keys the fulfilment and the cancellation of an order apart from its paid delivery" do
    paid, = store
    fulfilled, = store(topic: "orders/fulfilled")
    cancelled, = store(topic: "orders/cancelled")
    expect([paid.provider_ref, fulfilled.provider_ref, cancelled.provider_ref]).to eq(%w[5001 5001/fulfilled 5001/cancelled])
  end

  describe "#payment_event" do
    it "reads the stored payload as the webhook read it, keyed as the row" do
      paid, = described_class.receive!(provider: "shopify", order_id: 5002, topic: "orders/paid", name: "#9",
                                       payload: { "id" => 5002, "tags" => [LockerRental.draft_order_operating_tag],
                                                  "processed_at" => "2026-11-01T10:00:00Z", "total_price" => "12.50" })
      expect(paid.payment_event).to eq(Payments::PaymentEvent.new(
        provider: "shopify", provider_ref: paid.provider_ref, references: [Payments::Reference.new(kind: "locker")],
        amount: BigDecimal("12.5"), paid_at: Time.utc(2026, 11, 1, 10), cash: false
      ))
    end

    it "dates an order that names no time when it was received, and a fulfilled one as cash" do
      fulfilled, = store(5003, topic: "orders/fulfilled")
      fulfilled.update!(created_at: Time.utc(2026, 10, 1, 8))
      expect(fulfilled.payment_event)
        .to have_attributes(provider_ref: "5003/fulfilled", paid_at: Time.utc(2026, 10, 1, 8), cash: true)
    end

    it "reads a stored cancellation as one" do
      cancelled, = store(5004, topic: "orders/cancelled")
      expect(cancelled.payment_event).to have_attributes(provider_ref: "5004/cancelled", cancelled: true, cash: false)
    end
  end

  it "rejects a status outside received, applied and failed (database check)" do
    order, = store
    expect { order.update_columns(status: "done") }.to raise_error(ActiveRecord::StatementInvalid, /processed_orders_status_check/)
  end

  it "stores the delivery due now" do
    freeze_time
    order, = store
    expect(order.next_attempt_at).to eq(Time.current)
  end

  it "keeps the error class and a short message, never SQL" do
    expect(described_class.error_summary(ArgumentError.new("bad thing"))).to eq("ArgumentError: bad thing")
    expect(described_class.error_summary(ActiveRecord::StatementInvalid.new("PG::Error value=secret"))).to eq("ActiveRecord::StatementInvalid")
    expect(described_class.error_summary(ArgumentError.new("x" * 500)).length).to eq(200)
  end

  it "re-runs only a failed order, counting its attempts afresh" do
    order, = store
    freeze_time
    expect(order.reapply!).to be(false)
    order.update!(status: "failed", attempts: 10, last_error: "ArgumentError: bad")
    expect(order.reapply!).to be(true)
    expect(order.reload).to have_attributes(status: "received", attempts: 0, reported_at: nil, last_error: nil, next_attempt_at: Time.current)
  end

  it "does not re-run an order a concurrent run applied after it was loaded as failed" do
    order, = store
    order.update!(status: "failed")
    stale = described_class.find(order.id)
    order.update_columns(status: "applied", applied_at: Time.current) # the concurrent run commits
    expect(stale.reapply!).to be(false)
    expect(order.reload.status).to eq("applied")
  end

  describe "the run that holds the order" do
    let(:reports) { [] }
    let(:token) { (Time.current + described_class::LEASE).floor(6) }
    let(:order) { store.first.tap { |o| o.update_columns(leased_until: token) } }

    before { allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] } }

    it "counts the attempt when it starts, once, and only for the lease it holds" do
      now = Time.current.floor(6)
      attempts, fresh = described_class.start_run!(order.id, token, now: now)
      expect(attempts).to eq(1)
      expect(fresh).to eq(now + described_class::LEASE)
      expect(order.reload.leased_until).to eq(fresh)
      expect(described_class.start_run!(order.id, token)).to be_nil # the original token no longer matches
      expect(described_class.start_run!(order.id, token - 1.minute)).to be_nil
      expect(described_class.start_run!(order.id, nil)).to be_nil
      expect(order.reload.attempts).to eq(1)
    end

    it "does not start on an applied or failed order" do
      order.update_columns(status: "applied")
      expect(described_class.start_run!(order.id, token)).to be_nil
      order.update_columns(status: "failed")
      expect(described_class.start_run!(order.id, token)).to be_nil
      expect(order.reload.attempts).to eq(0)
    end

    it "records a failure without counting the attempt again, gives up the lease and sets the backoff" do
      order.update_columns(attempts: 3)
      freeze_time
      described_class.record_failure!(order.id, token, ArgumentError.new("bad"))
      expect(order.reload).to have_attributes(attempts: 3, status: "received", last_error: "ArgumentError: bad", leased_until: nil,
                                              next_attempt_at: Time.current + described_class.backoff(3))
    end

    it "marks the order failed when the failed run was the last attempt" do
      order.update_columns(attempts: described_class::MAX_ATTEMPTS)
      described_class.record_failure!(order.id, token, ArgumentError.new("bad"))
      expect(order.reload).to have_attributes(status: "failed", leased_until: nil)
    end

    it "changes nothing for a stale run, and reports a warning that carries no order data" do
      order.update_columns(leased_until: token + 1.hour, payload: { "email" => "customer@example.com" })
      error = ArgumentError.new("secret customer@example.com")
      described_class.record_failure!(order.id, token, error)
      expect(order.reload).to have_attributes(last_error: nil, leased_until: token + 1.hour, status: "received")
      reported, opts = reports.sole
      expect(reported).to be_a(ApplyProcessedOrderJob::StaleRunFailed)
      expect(opts[:severity]).to eq(:warning)
      expect(opts[:context]).to include(shopify_order_id: "5001", status: "received", error_class: "ArgumentError")
      expect([reported.message, opts[:context].to_s].join).not_to match(/secret|customer@example\.com/)
    end

    it "reports a failure of an order that no longer exists by its id" do
      described_class.record_failure!(order.id + 1000, token, ArgumentError.new("bad"))
      reported, opts = reports.sole
      expect(reported.message).to include("order #{order.id + 1000} failed")
      expect(opts[:context]).to include(shopify_order_id: nil, status: nil)
    end

    it "reports, and changes nothing, when the order is already applied" do
      order.update_columns(status: "applied", applied_at: Time.current)
      described_class.record_failure!(order.id, token, ArgumentError.new("bad"))
      expect(order.reload).to have_attributes(status: "applied", last_error: nil)
      expect(reports.sole.last[:context]).to include(status: "applied")
    end
  end

  describe "status scopes" do
    before { travel_to(Time.zone.parse("2026-11-18 12:00")) }

    def order(ref, **attributes)
      described_class.create!(provider: "shopify", provider_ref: ref, topic: "orders/paid", payload: {}, **attributes)
    end

    it "finds the received and the failed orders" do
      received = order("1")
      failed = order("2", status: "failed")
      order("3", status: "applied")

      expect(described_class.received).to contain_exactly(received)
      expect(described_class.failed).to contain_exactly(failed)
    end

    it "finds the received orders due for longer than STRANDED_AFTER" do
      stranded = order("1", next_attempt_at: described_class::STRANDED_AFTER.ago - 1.minute)
      order("2", next_attempt_at: described_class::STRANDED_AFTER.ago + 1.minute)
      order("3", status: "failed", next_attempt_at: 1.day.ago)

      expect(described_class.stranded).to contain_exactly(stranded)
    end

    it "finds the received orders waiting for a retry, not one running its first attempt" do
      retrying = order("1", attempts: 1, last_error: "Timeout::Error")
      order("2", attempts: 1, leased_until: 10.minutes.from_now)
      order("3", attempts: 2, last_error: "")
      order("4", status: "failed", attempts: 10, last_error: "Timeout::Error")

      expect(described_class.retrying).to contain_exactly(retrying)
    end
  end
end
