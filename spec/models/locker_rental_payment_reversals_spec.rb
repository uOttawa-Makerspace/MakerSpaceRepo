# frozen_string_literal: true

require "rails_helper"

# LockerRental#reverse_voided_payment and LockerPayment#reverse_voided!: a cash payment Shopify voided is reversed in
# the ledger once, and the rental goes back to awaiting payment only when its current term rests on that payment.
RSpec.describe LockerRental::PaymentReversals, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:now) { Time.utc(2026, 11, 17, 12) }
  let(:rental) { create(:locker_rental, :await_payment) }

  around { |example| travel_to(now) { example.run } }

  def paid(order_id = "8001") = rental.record_payment(shopify_order_id: order_id, amount: "25.00")

  def outcome_of(payment) = rental.reverse_voided_payment(payment)&.outcome

  describe "LockerPayment#reverse_voided!",
           mutant_expression: [
             "LockerPayment#reverse_voided!",
             "LockerPayment#record_reversal_in_ledger",
             "LockerPayment#record_in_ledger",
             "LockerPayment#link_ledger_entry",
           ] do
    it "reverses once: reversed_at, and one reversal entry pointing at the payment's entry, the status kept" do
      payment = paid
      expect(payment.reverse_voided!).to be(true)
      expect(payment).to have_attributes(status: "applied", reversed_at: now)
      reversal = PaymentLedgerEntry.reversal.sole
      expect(reversal).to have_attributes(reversed_entry_id: payment.ledger_entry_id, provider_ref: "8001",
                                          amount: BigDecimal("25.00"))
      expect(payment.reverse_voided!).to be(false)
      expect(PaymentLedgerEntry.reversal.count).to eq(1)
    end

    it "keeps the void time when staff later refund the held payment, and writes no second reversal" do
      payment = create(:locker_payment, :held, locker_rental: create(:locker_rental, :active))
      payment.reverse_voided!
      staff = create(:user, :staff)
      travel_back
      travel_to(now + 1.day) # a day after the void
      expect(payment.resolve!("refunded", by: staff)).to be(true)
      expect(payment.reload).to have_attributes(status: "refunded", reversed_at: now)
      expect(PaymentLedgerEntry.reversal.count).to eq(1)
    end

    it "does nothing to a payment staff already refunded" do
      payment = create(:locker_payment, :held, locker_rental: create(:locker_rental, :active))
      payment.resolve!("refunded", by: create(:user, :staff))
      expect { expect(payment.reverse_voided!).to be(false) }.not_to(change { [payment.reload.reversed_at, PaymentLedgerEntry.count] })
    end
  end

  it "sends an active rental its payment rests on back to awaiting payment, for the same term" do
    payment = paid
    term = rental.reload.owned_until
    claim = rental.payment_checkouts.create!(provider: "shopify", term: term.to_date) # a claim left open by a race
    expect(outcome_of(payment)).to eq(:returned)
    expect(rental.reload).to have_attributes(state: "await_payment", owned_until: term)
    expect(claim.reload.status).to eq("void")
  end

  it "does nothing more for a payment already reversed" do
    payment = paid
    rental.reverse_voided_payment(payment)
    expect(rental.reverse_voided_payment(payment.reload)).to be_nil
    expect(PaymentLedgerEntry.reversal.count).to eq(1)
  end

  it "keeps a rental whose payment was never applied" do
    rental.update!(state: :cancelled)
    payment = paid
    expect(outcome_of(payment)).to eq(:payment_not_applied)
    expect(rental.reload).to be_cancelled
    expect(payment.reload.reversed_at).to eq(now)
  end

  it "keeps a rental that is no longer active" do
    payment = paid
    rental.update!(state: :cancelled)
    expect(outcome_of(payment)).to eq(:rental_not_active)
    expect(rental.reload).to be_cancelled
  end

  it "keeps a rental a later payment pays for" do
    payment = paid
    create(:locker_payment, locker_rental: rental, shopify_order_id: "8002")
    expect(outcome_of(payment)).to eq(:later_payment)
    expect(rental.reload).to be_active
  end

  it "returns the rental when the later payment was reversed too" do
    payment = paid
    later = create(:locker_payment, locker_rental: rental, shopify_order_id: "8002")
    later.update_columns(reversed_at: now)
    expect(outcome_of(payment)).to eq(:returned)
  end

  it "keeps a rental the move is refused for, with the refusing messages, and leaves it unchanged" do
    payment = paid
    rental.rented_by.deactivate!
    reversal = rental.reverse_voided_payment(payment)
    expect(reversal).to have_attributes(outcome: :not_returnable, detail: include("Rented by"))
    expect(reversal).not_to be_returned
    expect(rental).to be_active
    expect(rental.reload).to be_active
  end

  describe "a held payment that was voided",
    mutant_expression: ["LockerRental::HeldPayments#entering_await_payment?",
                        "LockerRental::HeldPayments#payment_held?", "LockerRental::PaymentReversals"] do
    let(:rental) { create(:locker_rental, :active) }

    it "no longer blocks the move into awaiting payment, and is never applied by an assignment" do
      held = create(:locker_payment, :held, locker_rental: rental, hold_reason: "renter_ineligible")
      expect(rental.payment_held?).to be(true)
      held.reverse_voided!
      expect(rental.payment_held?).to be(false)
      expect(rental.settle_held_payments!(by: create(:user, :staff))).to eq(0)
      expect(held.reload).to be_held
      expect(LockerRental.with_held_payment).to include(rental) # still listed for staff to dismiss
    end
  end
end
