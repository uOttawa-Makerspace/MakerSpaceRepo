# frozen_string_literal: true

require "rails_helper"

# Held payments, method by method: what status a paid order gets, what a held one records and reports, and when it
# keeps a rental out of awaiting payment.
RSpec.describe LockerRental::HeldPayments, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:moment) { Time.utc(2026, 10, 20, 12, 0, 0) }
  let(:gid) { "gid://shopify/DraftOrder/1" }
  let(:other_gid) { "gid://shopify/DraftOrder/2" }
  let(:staff) { create(:user, :staff) }
  let(:rental) { create(:locker_rental, :await_payment) }

  def checkout(provider_id: gid, status: "open")
    PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: provider_id, status: status)
  end

  def held(of, reason, **columns)
    LockerPayment.create!(locker_rental: of, shopify_order_id: "h-#{LockerPayment.count + 1}", status: "held",
                          hold_reason: reason, paid_at: moment, **columns)
  end

  def reports
    @reports ||= [].tap do |list|
      allow(Rails.error).to receive(:report) { |error, **options| list << [error, options] }
    end
  end

  def pay(of = rental, **options) = of.record_payment(shopify_order_id: "o-1", **options)

  describe "why a paid order cannot be applied",
           mutant_expression: ["LockerRental::HeldPayments#unpayable_reason",
                               "LockerRental::HeldPayments#new_payment_status"] do
    it "is a voided checkout when the order names its draft" do
      checkout(status: "void")

      expect(pay(draft_gid: gid)).to have_attributes(status: "held", hold_reason: "checkout_void")
    end

    it "is nothing for an order paid through the open checkout" do
      checkout

      expect(pay(draft_gid: gid)).to have_attributes(status: "applied", hold_reason: nil)
    end

    it "is the cancellation, before anything else" do
      checkout(status: "void")
      rental.update!(state: :cancelled, decided_by: staff)

      expect(pay(draft_gid: gid).hold_reason).to eq("rental_cancelled")
    end

    it "is the renter's deactivation, or a charge the rental was already paid for" do
      paid = create(:locker_rental, :active).tap { |r| r.update_column(:paid_at, 2.days.ago) }
      rental.rented_by.deactivate!

      expect(pay.hold_reason).to eq("renter_ineligible")
      expect(paid.record_payment(shopify_order_id: "o-2").hold_reason).to eq("already_paid")
    end
  end

  describe "what a held payment records", mutant_expression: "LockerRental::HeldPayments#record_held_payment" do
    before { rental.update_column(:shopify_draft_order_id, gid) }

    it "marks the draft's checkout paid and keeps the rental's stored draft" do
      paid_through = checkout
      rental.update!(state: :cancelled, decided_by: staff)

      pay(draft_gid: gid)

      expect(paid_through.reload.status).to eq("paid")
      expect(rental.reload.shopify_draft_order_id).to eq(gid)
    end

    it "has the rental forget a draft paid through a voided checkout" do
      voided = checkout(status: "void")

      pay(draft_gid: gid)

      expect(voided.reload.status).to eq("paid")
      expect(rental.reload.shopify_draft_order_id).to be_nil
    end

    it "pays no checkout when the order names no draft" do
      claim = checkout(provider_id: nil)
      rental.update!(state: :cancelled, decided_by: staff)

      expect(pay).to have_attributes(status: "held")

      expect(claim.reload.status).to eq("open")
      expect(rental.reload.shopify_draft_order_id).to eq(gid)
    end
  end

  describe "the report of a held payment",
           mutant_expression: ["LockerRental::HeldPayments#report_held_payment",
                               "LockerRental::HeldPayments#record_held_payment"] do
    it "names the payment, rental, renter and reason as an error" do
      rental.update!(state: :cancelled, decided_by: staff)
      reports

      payment = pay

      expect(reports.map { |error, _| [error.class, error.message] }).to eq(
        [[LockerPayment::Held,
          "locker payment #{payment.id} (rental #{rental.id}, user #{rental.rented_by_id}) is held: rental_cancelled"]]
      )
      expect(reports.first.last).to eq(
        handled: true, severity: :error,
        context: { locker_payment_id: payment.id, locker_rental_id: rental.id, user_id: rental.rented_by_id,
                   hold_reason: "rental_cancelled" }
      )
    end

    it "waits for the surrounding transaction to commit" do
      rental.update!(state: :cancelled, decided_by: staff)
      reports
      during = nil

      LockerRental.transaction do
        pay
        during = reports.size
      end

      expect([during, reports.size]).to eq([0, 1])
    end
  end

  describe "a held payment for the rental itself", mutant_expression: "LockerRental::HeldPayments#payment_held?" do
    it "is one staff still have to decide on, for a payment that paid for this rental" do
      expect(rental.payment_held?).to be(false)
      held(rental, "already_paid")
      held(rental, "checkout_void", reversed_at: moment)
      held(rental, "rental_cancelled").update_columns(status: "dismissed", resolved_at: moment)
      expect(rental.payment_held?).to be(false)

      held(rental, "not_activatable")
      expect(rental.payment_held?).to be(true)
    end
  end

  describe "settling by assignment", mutant_expression: "LockerRental::HeldPayments#settle_held_payments!" do
    let(:active) { create(:locker_rental, :active) }

    it "never applies a payment Shopify has voided" do
      voided = held(active, "not_activatable", reversed_at: moment)

      expect(active.settle_held_payments!(by: staff)).to eq(0)
      expect(voided.reload.status).to eq("held")
    end
  end

  describe "a move into awaiting payment", mutant_expression: "LockerRental::HeldPayments#entering_await_payment?" do
    def refusal(of, **changes)
      of.assign_attributes(decided_by: staff, **changes)
      of.valid?
      of.errors.where(:state, :held_payment_undecided).any?
    end

    it "is refused while a payment is held" do
      active = create(:locker_rental, :active)
      held(active, "not_activatable")

      expect(refusal(active, state: :await_payment)).to be(true)
    end

    it "does not refuse other saves of such a rental" do
      held(rental, "not_activatable")

      expect(refusal(rental, staff_notes: "note")).to be(false)
      expect(refusal(rental, state: :cancelled)).to be(false)
    end
  end
end
