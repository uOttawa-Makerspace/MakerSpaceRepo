# frozen_string_literal: true

require "rails_helper"

# The cancellation of a locker order paid in cash: what is reversed, what staff are told and what is reported (wording
# and ids), and that the mails and the draft sync run after the commit (shop_order_routing_spec.rb covers the whole
# flow through the webhook). No Shopify call is made.
RSpec.describe ShopOrderApplier::LockerCancellationHandler,
               mutant_expression: ["ShopOrderApplier::LockerCancellationHandler*", "ProcessedOrder#applied?"] do
  include ShopOrderApplierSpecHelpers
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:rental) { create(:locker_rental, :await_payment) }
  let!(:reports) { capture_reports }

  around { |example| travel_to(Time.utc(2026, 11, 15, 12)) { example.run } }

  before do
    block_external_http!
    ActionMailer::Base.deliveries.clear
  end

  def locker_order(**extra)
    { id: 7001, name: "#7001", tags: [LockerRental.draft_order_operating_tag],
      metafields: [makerepo_field("locker_db_reference", rental.id)] }.merge(extra)
  end

  # The order's cash payment, recorded from its applied orders/fulfilled delivery.
  def paid_in_cash
    apply_order(locker_order(financial_status: "pending"), topic: "orders/fulfilled")
    reports.clear
    LockerPayment.find_by!(shopify_order_id: "7001")
  end

  def cancel(**extra)
    perform_enqueued_jobs(only: ApplicationMailer.delivery_job) do
      payload = locker_order(financial_status: "voided", cancel_reason: "customer", **extra)
      apply_order(payload, topic: "orders/cancelled")
    end
  end

  def reported = reports.map { |error, context| [error.class, error.message, context] }

  def staff_notice = ActionMailer::Base.deliveries.find { |m| m.subject.include?("Cash payment voided") }

  it "tells staff the rental is back to awaiting payment when the reversal sends it back" do
    paid_in_cash

    cancel

    expect(rental.reload).to be_await_payment
    expect(staff_notice.body.encoded).to include("The rental is back to awaiting payment")
    expect(staff_notice.body.encoded).not_to include("The rental was not changed")
  end

  describe "a reversal that keeps the rental as it is" do
    before { rental.update!(state: :cancelled) }

    it "refuses it on the order, reports it with the payment and rental ids, and tells staff why" do
      payment = paid_in_cash

      order = cancel

      expect(order.last_error)
        .to eq("refused: locker payment #{payment.id} reversed, rental #{rental.id} kept: payment_not_applied")
      expect(reported).to eq([[ShopOrderApplier::LockerReversalKept,
                               "locker order 7001 was voided; its rental was kept: payment_not_applied",
                               { shopify_order_id: "7001", locker_payment_id: payment.id,
                                 locker_rental_id: rental.id }]])
      expect(staff_notice.body.encoded).to include("the payment was never applied")
    end

    it "keeps the order applied and reports a staff notice that fails after the commit" do
      paid_in_cash
      allow(LockerMailer).to receive(:with).and_raise(ActiveRecord::ConnectionNotEstablished, "queue down")

      order = cancel

      expect(order.status).to eq("applied")
      expect(reported.map { |klass, _, context| [klass, context] })
        .to include([ApplyProcessedOrderJob::PostCommitSideEffectFailed,
                     { shopify_order_id: "7001/cancelled", side_effect: "locker_payment_voided_mail",
                       error_class: "ActiveRecord::ConnectionNotEstablished" }])
    end
  end

  it "keeps the order applied and reports a draft sync that fails after the commit" do
    paid_in_cash
    allow_any_instance_of(LockerRental).to receive(:sync_shopify_draft_order_after_commit)
      .and_raise(ActiveRecord::ConnectionNotEstablished, "down")

    order = cancel

    expect([order.status, rental.reload.state]).to eq(%w[applied await_payment])
    expect(reported.map { |_, _, context| context[:side_effect] }).to eq(["locker_draft_sync"])
  end

  describe "a cash order cancelled without its payment voided" do
    it "is refused and reported with the payment id and the order's status" do
      payment = paid_in_cash

      order = cancel(financial_status: "pending")

      expect(order.last_error).to eq("refused: locker payment #{payment.id} not reversed: cancelled order is pending")
      expect(reported).to eq([[ShopOrderApplier::LockerCashOrderNotVoided,
                               "locker order 7001 was cancelled without its cash payment voided",
                               { shopify_order_id: "7001", locker_payment_id: payment.id,
                                 financial_status: "pending" }]])
      expect(payment.reload.reversed_at).to be_nil
    end

    it "says so when the order carries no status" do
      payment = paid_in_cash

      order = apply_order(locker_order(cancel_reason: "customer"), topic: "orders/cancelled")

      expect(order.last_error).to eq("refused: locker payment #{payment.id} not reversed: cancelled order is no status")
      expect(reports.sole.last).to include(financial_status: "")
    end

    it "keeps only the first 32 characters of a long status" do
      paid_in_cash

      order = cancel(financial_status: "x" * 40)

      expect(order.last_error).to end_with("cancelled order is #{'x' * 32}")
      expect(reports.sole.last).to include(financial_status: "x" * 32)
    end
  end

  it "retries a cancellation whose cash delivery is stored but not applied yet, naming the order" do
    ProcessedOrder.receive!(provider: "shopify", order_id: "7001", topic: "orders/fulfilled",
                            payload: JSON.parse(locker_order(financial_status: "pending").to_json))

    expect { apply_order(locker_order(financial_status: "voided"), topic: "orders/cancelled") }
      .to raise_error(ShopOrderApplier::CashPaymentNotApplied, "cash delivery of order 7001 is not applied yet")
  end
end
