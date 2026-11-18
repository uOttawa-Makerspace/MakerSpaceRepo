# frozen_string_literal: true

require "rails_helper"

# A cash delivery (orders/fulfilled) and the voided cancellation of the same order applied at the same time, on real
# connections with committed data. The cancellation is paused after it found no cash delivery, still uncommitted, and
# the delivery is stored and applied meanwhile. Without the per-order lock (ProcessedOrder.lock_order!) neither sees
# the other and the payment is never reversed; with it the delivery waits, then finds the applied cancellation and
# reverses the payment. Deterministic interleaving: the main thread waits until Postgres reports a backend blocked on a
# lock.
RSpec.describe ShopOrderApplier, "cash delivery and cancellation under concurrency", type: :model do
  self.use_transactional_tests = false
  include ActiveJob::TestHelper

  let!(:rental) { create(:locker_rental, :await_payment) }
  let(:order_id) { 8_200_000_000_001 }
  let(:tag) { LockerRental.draft_order_operating_tag }

  def body(financial_status)
    JSON.parse({ id: order_id, name: "#X", tags: [tag], financial_status: financial_status,
                 metafields: [{ namespace: "makerepo", key: "locker_db_reference", value: rental.id.to_s }] }.to_json)
  end

  def store(topic, financial_status)
    ProcessedOrder.receive!(provider: "shopify", order_id: order_id, topic: topic, payload: body(financial_status)).first
  end

  before { block_external_http! }

  after do
    delete_locker_payment_records([rental.id])
    ProcessedOrder.where("provider_ref LIKE ?", "#{order_id}%").delete_all
    renter = rental.rented_by_id
    decider = rental.decided_by_id
    LockerRental.where(id: rental.id).delete_all
    locker = Locker.find_by(id: rental.locker_id)
    locker&.destroy
    locker&.locker_size&.destroy
    User.unscoped.where(id: [renter, decider]).delete_all
  end

  def wait_until_blocked_on_lock(release, timeout: 5)
    deadline = Time.current + timeout
    loop do
      blocked = ActiveRecord::Base.connection.select_value(
        "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
      ).to_i
      return if blocked.positive?
      (release << true; raise "no backend became blocked") if Time.current > deadline

      Thread.pass
    end
  end

  # Starts the cancellation and parks it right after it looked for the cash delivery (and found none).
  def start_paused_cancellation
    paused = Queue.new
    resume = Queue.new
    allow_any_instance_of(ShopOrderApplier::LockerCancellationHandler).to receive(:cash_delivery)
      .and_wrap_original do |original|
        found = original.call
        paused << true
        resume.pop(timeout: ThreadPause::PARKED_TIMEOUT)
        found
      end
    cancellation = store("orders/cancelled", "voided")
    thread = in_thread { described_class.new(cancellation).call }
    ThreadPause.await(paused)
    [thread, resume]
  end

  def apply_delivery = described_class.new(store("orders/fulfilled", "pending")).call

  it "without the per-order lock the payment is missed: the cash delivery does not see the uncommitted cancellation" do
    allow(ProcessedOrder).to receive(:lock_order!)
    thread, resume = start_paused_cancellation
    apply_delivery
    resume << true
    expect(thread.value).not_to be_a(StandardError)

    expect(LockerPayment.find_by!(shopify_order_id: order_id.to_s).reversed_at).to be_nil
    expect(rental.reload).to be_active
  end

  it "with it the cash delivery waits, then reverses the payment once" do
    thread, resume = start_paused_cancellation
    delivery = in_thread { perform_enqueued_jobs { apply_delivery } }
    wait_until_blocked_on_lock(resume)
    resume << true
    expect([thread.value, delivery.value]).to all(satisfy { |v| !v.is_a?(StandardError) })

    payment = LockerPayment.find_by!(shopify_order_id: order_id.to_s)
    expect(payment.reversed_at).to be_present
    expect(PaymentLedgerEntry.where(reversed_entry_id: payment.ledger_entry_id).count).to eq(1)
    expect(rental.reload).to be_await_payment
    expect(ProcessedOrder.where("provider_ref LIKE ?", "#{order_id}%").pluck(:status)).to all(eq("applied"))
  end
end
