# frozen_string_literal: true

require "rails_helper"

# rubocop:disable Rails/SkipsModelValidations -- sets up stored states that validations and callbacks would not write

# The inbox scheduler of ProcessedOrder (what is handed out, failed, reported and purged, and when) pinned by its
# outcomes: the rows it changes, the values it returns and what it reports. The job specs
# (dispatch_due_orders_job_spec.rb, apply_processed_order_job_spec.rb) pin the runs end to end.
RSpec.describe ProcessedOrder, "scheduling", type: :model,
  mutant_expression: [
    "ProcessedOrder.dispatch_due",
    "ProcessedOrder.fail_exhausted",
    "ProcessedOrder.report_dispatch_failure",
    "ProcessedOrder.report_stranded",
    "ProcessedOrder.purge_payloads!",
    "ProcessedOrder.voided_cancellation_applied?",
    "ProcessedOrder.lock_order!",
    "ProcessedOrder#reapply!",
    "ProcessedOrder.backoff",
    "ProcessedOrder.start_run!",
    "ProcessedOrder.record_failure!",
    "ProcessedOrder.report_attempt",
    "ProcessedOrder.report_unrecorded",
    "ProcessedOrder.refusal_note",
    "ProcessedOrder.receive!",
    "ProcessedOrder.error_summary",
  ] do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:now) { Time.zone.local(2026, 11, 3, 12, 0, 0) }
  let(:reports) { [] }

  before do
    allow(Rails.error).to receive(:report) do |error, **opts|
      reports << [error, opts]
      nil
    end
  end

  def stored(ref, due_in: 0.seconds, topic: "orders/paid", payload: { "id" => ref }, **columns)
    order, = described_class.receive!(provider: "shopify", order_id: ref, topic: topic, payload: payload)
    order.update_columns({ status: "received", attempts: 0, next_attempt_at: now + due_in }.merge(columns))
    order
  end

  describe ".refusal_note" do
    it "joins the refusals with a semicolon after the prefix, within 200 characters, and is nil for none" do
      expect(described_class.refusal_note(%w[one two])).to eq("refused: one; two")
      expect(described_class.refusal_note([])).to be_nil
      expect(described_class.refusal_note(["x" * 300]).length).to eq(200)
    end
  end

  describe ".receive!" do
    def received_with(name)
      described_class.receive!(provider: "shopify", order_id: 77, topic: "orders/paid", payload: { "id" => 77 }, 
name: name).first
    end

    it "keeps the order name as text of at most 64 characters, and none for a blank one" do
      expect(received_with("#1001").order_name).to eq("#1001")
      described_class.delete_all
      expect(received_with(1002).order_name).to eq("1002")
      described_class.delete_all
      expect(received_with("n" * 100).order_name).to eq("n" * 64)
      described_class.delete_all
      expect(received_with("  ").order_name).to be_nil
      described_class.delete_all
      expect(received_with(nil).order_name).to be_nil
    end
  end

  describe ".start_run!" do
    it "refuses to run inside a caller's transaction, naming itself" do
      order = stored(1, leased_until: now)
      expect { ApplicationRecord.transaction { described_class.start_run!(order.id, order.leased_until) } }
        .to raise_error(ArgumentError, "start_run must run as its own transaction")
    end
  end

  describe ".record_failure!" do
    let(:error) { ArgumentError.new("bad") }

    it "records nothing for a run without a token, even on an order that has no lease" do
      order = stored(1, attempts: 1, leased_until: nil)

      described_class.record_failure!(order.id, nil, error)

      expect(order.reload).to have_attributes(last_error: nil, status: "received")
      expect(reports.sole.first).to be_a(ApplyProcessedOrderJob::StaleRunFailed)
    end

    it "fails the order, keeping the error summary, when attempts are past the maximum too" do
      order = stored(1, attempts: described_class::MAX_ATTEMPTS + 1, leased_until: now)

      described_class.record_failure!(order.id, order.leased_until, error)

      expect(order.reload).to have_attributes(status: "failed", last_error: "ArgumentError: bad", leased_until: nil)
    end

    it "logs the class only, and does not raise, when the failure cannot be recorded" do
      order = stored(1, attempts: 1, leased_until: now)
      allow(described_class).to receive(:where).and_raise(ActiveRecord::StatementInvalid, "secret sql")
      allow(Rails.logger).to receive(:error)

      expect { described_class.record_failure!(order.id, order.leased_until, error) }.not_to raise_error

      expect(Rails.logger).to have_received(:error)
        .with("[ProcessedOrder] could not record the failure of #{order.id}: ActiveRecord::StatementInvalid")
    end

    it "reports the retry at attempts 1 and 5 as handled warnings, and the final failure as a handled error" do
      first = stored(1, attempts: 1, leased_until: now)
      last = stored(2, attempts: described_class::MAX_ATTEMPTS, leased_until: now)
      fifth = stored(3, attempts: 5, leased_until: now)

      described_class.record_failure!(first.id, first.leased_until, error)
      described_class.record_failure!(last.id, last.leased_until, error)
      described_class.record_failure!(fifth.id, fifth.leased_until, error)

      retrying, failed, retrying_again = reports
      expect(retrying_again.first).to be_a(ApplyProcessedOrderJob::OrderApplyRetrying)
      expect(retrying_again.first.message).to eq("order 3 failed attempt 5, retrying (ArgumentError)")
      expect(retrying_again.last).to eq(handled: true, severity: :warning,
                                        context: { shopify_order_id: "3", attempts: 5, error_class: "ArgumentError" })
      expect(retrying.first).to be_a(ApplyProcessedOrderJob::OrderApplyRetrying)
      expect(retrying.first.message).to eq("order 1 failed attempt 1, retrying (ArgumentError)")
      expect(retrying.last).to eq(handled: true, severity: :warning,
                                  context: { shopify_order_id: "1", attempts: 1, error_class: "ArgumentError" })
      expect(failed.first).to be_a(ApplyProcessedOrderJob::OrderApplyFailed)
      expect(failed.first.message).to eq("order 2 could not be applied after 10 attempts (ArgumentError)")
      expect(failed.last).to eq(handled: true, severity: :error,
                                context: { shopify_order_id: "2", attempts: 10, error_class: "ArgumentError" })
    end

    it "reports a run that does not hold the order as a handled warning naming the order, or its id when it is gone" do
      order = stored(1, status: "applied")

      described_class.record_failure!(order.id, now, error)
      described_class.record_failure!(order.id + 1000, now, error)

      held, gone = reports
      expect(held.first).to be_a(ApplyProcessedOrderJob::StaleRunFailed)
      expect(held.first.message).to eq("a run of order 1 failed without holding it (ArgumentError)")
      expect(held.last).to eq(handled: true, severity: :warning,
                              context: { shopify_order_id: "1", status: "applied", error_class: "ArgumentError",
                                         note: "failure of a run that no longer holds the order" })
      expect(gone.first.message).to eq("a run of order #{order.id + 1000} failed without holding it (ArgumentError)")
    end

    it "reports nothing for a failed attempt that is not at attempt 1, 5 or the last" do
      orders = [2, 4, 6, 9].map { |attempts| stored(attempts, attempts: attempts, leased_until: now) }

      orders.each { |order| described_class.record_failure!(order.id, order.leased_until, error) }

      expect(orders.map { |order| order.reload.last_error }).to all(eq("ArgumentError: bad"))
      expect(reports).to be_empty
    end
  end

  describe "without a given time" do
    it "uses the current time to hand out, fail, report and purge" do
      spent = stored(1, attempts: described_class::MAX_ATTEMPTS, due_in: -3.hours, leased_until: now - 1.minute)
      stranded = stored(2, due_in: -3.hours)
      old = stored(3, status: "applied", applied_at: now - 1.year)

      travel_to(now) do
        expect(described_class.fail_exhausted).to eq([spent.provider_ref])
        expect(described_class.report_stranded).to eq([stranded.provider_ref])
        expect(described_class.purge_payloads!).to eq(1)
        expect(described_class.dispatch_due).to eq([stranded.id])
      end

      expect(stranded.reload.leased_until).to eq(now + described_class::LEASE)
      expect(old.reload.payload).to eq({})
    end

    it "uses the time given to dispatch_due when failing the spent orders, not the current time" do
      spent = stored(1, attempts: described_class::MAX_ATTEMPTS, leased_until: now + 1.minute)

      described_class.dispatch_due(now: now)

      expect(spent.reload.status).to eq("received")
    end

    it "starts no run for a nil token, without raising inside a caller's transaction" do
      order = stored(1)

      expect(ApplicationRecord.transaction { described_class.start_run!(order.id, nil) }).to be_nil
    end
  end

  describe ".error_summary" do
    def invalid_record_error
      record = User.new
      record.validate
      ActiveRecord::RecordInvalid.new(record)
    end

    it "names the class only for a database error, even a subclass of it, so no SQL or value reaches the row" do
      expect(described_class.error_summary(ActiveRecord::RecordNotUnique.new("PG: key (email)=(a@b.c)"))).to eq("ActiveRecord::RecordNotUnique")
    end

    it "gives the full validation messages of the record as a sentence" do
      error = invalid_record_error
      summary = described_class.error_summary(error)
      expect(summary).to eq("ActiveRecord::RecordInvalid: #{error.record.errors.full_messages.to_sentence}".first(200))
      expect(summary).to include(" and ")
    end

    it "gives the class only for a validation error that names no record" do
      expect(described_class.error_summary(ActiveRecord::RecordInvalid.new)).to eq("ActiveRecord::RecordInvalid")
    end

    it "gives the message of any other error, as text, from its message and not its to_s" do
      custom = Class.new(StandardError) do
        def message = :symbol_message
        def to_s = "to_s text"
      end
      stub_const("SpecCustomError", custom)

      expect(described_class.error_summary(SpecCustomError.new)).to eq("SpecCustomError: symbol_message")
      expect(described_class.error_summary(StandardError.new(""))).to eq("StandardError")
    end
  end

  describe ".backoff" do
    it "is a duration of attempts to the fifth power plus a minute, in seconds" do
      expect(described_class.backoff(1)).to eq(61.seconds)
      expect(described_class.backoff(3)).to eq(303.seconds)
      expect(described_class.backoff(9)).to be_a(ActiveSupport::Duration)
      expect(described_class.backoff(9).to_i).to eq(59_109)
    end
  end

  describe ".lock_order!" do
    def advisory_lock_held?(key)
      described_class.connection.select_value(
        "SELECT EXISTS (SELECT 1 FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid() " \
        "AND ((classid::bigint << 32) | objid::bigint) = hashtextextended(#{described_class.connection.quote(key)}, 0))"
      )
    end

    it "takes the transaction lock of that provider's order, and no other order's" do
      ApplicationRecord.transaction do
        described_class.lock_order!(provider: "shopify", order_id: 4711)

        expect(advisory_lock_held?("shopify/4711")).to be(true)
        expect(advisory_lock_held?("shopify/4712")).to be(false)
        expect(advisory_lock_held?("other/4711")).to be(false)
      end
    end
  end

  describe ".voided_cancellation_applied?" do
    def cancellation(order_id, status: "applied", financial_status: "voided", provider: "shopify")
      row, = described_class.receive!(provider: provider, order_id: order_id, topic: "orders/cancelled",
                                      payload: { "id" => order_id, "financial_status" => financial_status })
      row.update_columns(status: status)
    end

    def applied?(order_id = 91, provider: "shopify")
      described_class.voided_cancellation_applied?(provider: provider, order_id: order_id)
    end

    it "is true only for an applied cancellation of that provider's order whose financial status is voided" do
      cancellation(91)
      cancellation(92, financial_status: "refunded")
      cancellation(93, status: "received")
      cancellation(94, status: "failed")
      cancellation(95, provider: "other")

      expect(applied?(91)).to be(true)
      expect(applied?(92)).to be(false)
      expect(applied?(93)).to be(false)
      expect(applied?(94)).to be(false)
      expect(applied?(95)).to be(false)
      expect(applied?(95, provider: "other")).to be(true)
      expect(applied?(96)).to be(false)
    end

    it "does not take the order's paid or fulfilled delivery for its cancellation" do
      stored(97, status: "applied", payload: { "id" => 97, "financial_status" => "voided" })
      stored(97, status: "applied", topic: "orders/fulfilled", payload: { "id" => 97, "financial_status" => "voided" })

      expect(applied?(97)).to be(false)
    end
  end

  describe "#reapply!" do
    it "puts only that failed order back to received, due now, with its schedule, lease and error cleared" do
      failed = stored(1, status: "failed", attempts: 10, last_error: "boom", leased_until: now + 1.hour,
                         reported_at: now - 1.hour,
                         due_in: -3.hours)
      other = stored(2, status: "failed", attempts: 10, last_error: "boom")

      expect(failed.reapply!(now: now)).to be(true)

      expect(failed.reload).to have_attributes(status: "received", attempts: 0, next_attempt_at: now, leased_until: nil,
                                               last_error: nil, reported_at: nil, updated_at: now)
      expect(other.reload).to have_attributes(status: "failed", attempts: 10, last_error: "boom")
    end

    it "returns false and changes nothing for an order that is not failed any more" do
      applied = stored(3, status: "applied", attempts: 2, last_error: "refused: x")

      expect(applied.reapply!(now: now)).to be(false)
      expect(applied.reload).to have_attributes(status: "applied", attempts: 2, last_error: "refused: x")
    end
  end

  describe ".purge_payloads!" do
    let(:retention) { described_class::PAYLOAD_RETENTION }

    it "blanks only the applied orders older than the retention, stamps them, and returns how many" do
      old = stored(1, status: "applied", applied_at: now - retention - 1.second)
      edge = stored(2, status: "applied", applied_at: now - retention)
      recent = stored(3, status: "applied", applied_at: now - 1.day)
      waiting = stored(4, status: "received", applied_at: now - 1.year)
      failed = stored(5, status: "failed", applied_at: now - 1.year)

      expect(described_class.purge_payloads!(now: now)).to eq(1)

      expect(old.reload.payload).to eq({})
      expect(old.updated_at).to eq(now)
      [edge, recent, waiting, failed].each do |order|
 expect(order.reload.payload).to eq("id" => order.provider_ref.to_i) end
      expect(recent.updated_at).not_to eq(now)
    end

    it "works through more rows than one batch" do
      stub_const("ProcessedOrder::BATCH", 2)
      orders = Array.new(5) { |i| stored(i + 1, status: "applied", applied_at: now - retention - 1.day) }

      expect(described_class.purge_payloads!(now: now)).to eq(5)
      expect(orders.map { |order| order.reload.payload }).to all(eq({}))
    end
  end

  describe ".fail_exhausted" do
    let(:max) { described_class::MAX_ATTEMPTS }

    it "fails only the order asked for when given an id" do
      asked = stored(1, attempts: max)
      other = stored(2, attempts: max)

      expect(described_class.fail_exhausted(id: asked.id, now: now)).to eq([asked.provider_ref])

      expect(asked.reload.status).to eq("failed")
      expect(other.reload.status).to eq("received")
    end

    it "reports each failed order once, with its ref and attempts and no order data" do
      refs = [stored(1, attempts: max), stored(2, attempts: max)].map(&:provider_ref)

      described_class.fail_exhausted(now: now)

      expect(reports.map(&:first)).to all(be_a(ApplyProcessedOrderJob::OrderApplyFailed))
      expect(reports.map { |error, opts| [error.message, opts] }).to match_array(refs.map do |ref|
        ["order #{ref} could not be applied after #{max} attempts (the last one did not finish)",
         { handled: true, severity: :error,
           context: { shopify_order_id: ref, attempts: max, error_class: "AttemptDidNotFinish" } }]
      end)
    end

    it "logs, by ref and error class only, a report that raised and still fails the order" do
      spent = stored(1, attempts: max)
      allow(Rails.error).to receive(:report).and_raise(RuntimeError, "report down with secret")
      allow(Rails.logger).to receive(:error)

      expect(described_class.fail_exhausted(now: now)).to eq([spent.provider_ref])

      expect(spent.reload.status).to eq("failed")
      expect(Rails.logger).to have_received(:error)
        .with("[ProcessedOrder] could not report spent order #{spent.provider_ref}: RuntimeError")
    end

    it "fails no order and reports the class only when the update raises, also inside a caller's transaction" do
      spent = stored(1, attempts: max)
      allow(described_class.connection).to(receive(:select_rows).and_wrap_original do |original, *|
 original.call("SELECT 1/0") end)

      result = nil
      ApplicationRecord.transaction do
        result = described_class.fail_exhausted(now: now)
        expect(described_class.where(id: spent.id).pick(:status)).to eq("received") # the transaction is still usable
      end

      expect(result).to eq([])
      error, opts = reports.sole
      expect(error).to be_a(ProcessedOrder::SpentOrderStepFailed)
      expect(opts).to eq(handled: true, severity: :error, 
context: { step: "fail_exhausted", error_class: "ActiveRecord::StatementInvalid" })
    end
  end

  describe ".dispatch_due" do
    let(:queued) { [] }

    def lease(order) = order.reload.leased_until

    it "fails only the asked-for spent order when given an id, and hands out only that order" do
      spent = stored(1, attempts: described_class::MAX_ATTEMPTS)
      other_spent = stored(2, attempts: described_class::MAX_ATTEMPTS)
      due = stored(3)
      also_due = stored(4)

      expect(described_class.dispatch_due(id: due.id, now: now)).to eq([due.id])
      expect(also_due.reload.leased_until).to be_nil
      expect([spent, other_spent].map { |order| order.reload.status }).to eq(%w[received received])

      described_class.dispatch_due(id: spent.id, now: now)
      expect([spent.reload.status, other_spent.reload.status]).to eq(%w[failed received])
    end

    it "hands out at most BATCH orders, the longest due first" do
      stub_const("ProcessedOrder::BATCH", 2)
      third = stored(1, due_in: -1.minute)
      first = stored(2, due_in: -3.minutes)
      second = stored(3, due_in: -2.minutes)

      expect(described_class.dispatch_due(now: now)).to eq([first.id, second.id])

      expect(lease(first)).to eq(now + described_class::LEASE)
      expect(lease(third)).to be_nil
    end

    it "gives back the lease of the order whose job was not queued, and no other order's" do
      refused = stored(1, due_in: -2.minutes)
      accepted = stored(2, due_in: -1.minute)
      allow(ApplyProcessedOrderJob).to receive(:perform_later) { |id, _token| id == accepted.id }

      expect(described_class.dispatch_due(now: now)).to eq([accepted.id])

      expect(lease(refused)).to be_nil
      expect(lease(accepted)).to eq(now + described_class::LEASE)
    end

    it "leaves a lease alone that was handed out again between the hand-out and the failed queueing" do
      order = stored(1)
      newer = now + 2.hours
      allow(ApplyProcessedOrderJob).to receive(:perform_later) do |id, _token|
        described_class.where(id: id).update_all(leased_until: newer)
        false
      end

      expect(described_class.dispatch_due(now: now)).to eq([])

      expect(lease(order)).to eq(newer)
    end

    it "reports a failed queueing as handled, with its class only, and goes on to the next order" do
      first = stored(1, due_in: -2.minutes)
      second = stored(2, due_in: -1.minute)
      allow(ApplyProcessedOrderJob).to receive(:perform_later) do |id, _token|
        raise ActiveRecord::ConnectionNotEstablished, "secret detail" if id == first.id

        true
      end

      expect(described_class.dispatch_due(now: now)).to eq([second.id])

      error, opts = reports.sole
      expect(error).to be_a(ProcessedOrder::DispatchFailed)
      expect(error.message).to eq("queueing order #{first.id} failed (ActiveRecord::ConnectionNotEstablished)")
      expect(opts).to eq(handled: true, severity: :error,
                         context: { step: "queue_order", order_id: first.id,
                                    error_class: "ActiveRecord::ConnectionNotEstablished" })
    end

    it "logs by class only, and does not raise, when even the report of a queueing failure raises" do
      stored(1)
      allow(ApplyProcessedOrderJob).to receive(:perform_later).and_raise(ActiveRecord::ConnectionNotEstablished, 
"secret detail")
      allow(Rails.error).to receive(:report).and_raise(RuntimeError, "report down")
      allow(Rails.logger).to receive(:error)

      expect(described_class.dispatch_due(now: now)).to eq([])

      expect(Rails.logger).to have_received(:error)
        .with("[ProcessedOrder] could not report ProcessedOrder::DispatchFailed: RuntimeError")
    end
  end

  describe ".report_stranded" do
    it "reports each stranded order handled and as an error, ids and attempts only, and returns the refs reported" do
      stranded = stored(1, due_in: -3.hours, attempts: 2)
      fresh = stored(2, due_in: -1.hour)
      stored(3, due_in: -3.hours, status: "applied")
      also_stranded = stored(4, due_in: -4.hours, attempts: 3)

      expect(described_class.report_stranded(now: now)).to contain_exactly(stranded.provider_ref, 
also_stranded.provider_ref)

      expect(reports.size).to eq(2)
      error, opts = reports.find { |_, o| o[:context][:shopify_order_id] == stranded.provider_ref }
      expect(error).to be_a(DispatchDueOrdersJob::StrandedOrder)
      expect(error.message).to eq("order #{stranded.provider_ref} has been waiting to be applied for over 2 hours")
      expect(opts).to eq(handled: true, severity: :error, 
context: { shopify_order_id: stranded.provider_ref, attempts: 2 })
      expect(stranded.reload.reported_at).to eq(now)
      expect(fresh.reload.reported_at).to be_nil
    end
  end
end
# rubocop:enable Rails/SkipsModelValidations
