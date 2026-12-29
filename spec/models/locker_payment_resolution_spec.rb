# frozen_string_literal: true

require "rails_helper"


# What staff's decision on a held payment, the settlement by an assignment and Shopify's void write, and how a Shopify
# amount is read, by the stored rows and the values returned.
RSpec.describe LockerPayment, "resolution and amounts", type: :model,
  mutant_expression: [
    "LockerPayment.money",
    "LockerPayment#resolve!",
    "LockerPayment#resolution_columns",
    "LockerPayment#first_reversal_time",
    "LockerPayment#mark_applied!",
    "LockerPayment#reverse_voided!",
    "LockerPayment#record_reversal_in_ledger",
    "LockerPayment#record_in_ledger",
    "LockerPayment#link_ledger_entry",
  ] do
  include ActiveSupport::Testing::TimeHelpers

  let(:staff) { create(:user, :staff) }
  let(:moment) { Time.zone.local(2026, 11, 3, 12, 0, 0) }

  describe ".money" do
    it "reads a padded Shopify string, rounding to cents, and raises with the reason for anything else" do
      expect(described_class.money(" 12.5 ")).to eq(BigDecimal("12.5"))
      expect(described_class.money(" 5")).to eq(5)
      expect(described_class.money("5 ")).to eq(5)
      expect(described_class.money(7)).to eq(7)
      expect(described_class.money("   ")).to be_nil
      expect(described_class.money("99999999.994")).to eq(BigDecimal("99999999.99"))
      expect { described_class.money("abc") }.to raise_error(ArgumentError, "malformed amount")
      expect { described_class.money("Infinity") }.to raise_error(ArgumentError, "malformed amount")
      expect { described_class.money("-0.01") }.to raise_error(ArgumentError, "amount out of range")
      expect { described_class.money("99999999.995") }.to raise_error(ArgumentError, "amount out of range")
    end
  end

  describe "#resolve!" do
    it "stores who, when and the cleaned note, and sets reversed_at only for a refund" do
      refunded = create(:locker_payment, :held)
      dismissed = create(:locker_payment, :held)

      travel_to(moment) do
        expect(refunded.resolve!("refunded", by: staff, note: "  a\u0000b  ")).to be(true)
        expect(dismissed.resolve!(:dismissed, by: staff)).to be(true)
      end

      expect(refunded).to have_attributes(status: "refunded", resolved_by_id: staff.id, resolved_at: moment,
                                          updated_at: moment, resolution_note: "ab", reversed_at: moment)
      expect(dismissed.reload).to have_attributes(status: "dismissed", resolved_by_id: staff.id, resolved_at: moment,
                                                  updated_at: moment, resolution_note: nil, reversed_at: nil)
    end

    it "writes the reversal of the payment's ledger entry for a refund only, once" do
      refunded = create(:locker_payment, :held)
      dismissed = create(:locker_payment, :held)

      refunded.resolve!("refunded", by: staff)
      dismissed.resolve!("dismissed", by: staff)

      expect(PaymentLedgerEntry.where(provider_ref: refunded.shopify_order_id).pluck(:kind)).to contain_exactly(
"payment", "reversal")
      expect(PaymentLedgerEntry.where(provider_ref: dismissed.shopify_order_id).pluck(:kind)).to be_empty
      expect(refunded.resolve!("refunded", by: staff)).to be(false)
      expect(PaymentLedgerEntry.where(provider_ref: refunded.shopify_order_id).count).to eq(2)
    end

    it "keeps the time a held payment was first reversed when it is then refunded" do
      payment = create(:locker_payment, :held)
      voided_at = moment - 2.days
      payment.update_columns(reversed_at: voided_at)

      travel_to(moment) { payment.resolve!("refunded", by: staff) }

      expect(payment.reload).to have_attributes(status: "refunded", reversed_at: voided_at)
    end

    it "names an unknown resolution in the error and changes nothing" do
      payment = create(:locker_payment, :held)

      expect { payment.resolve!("applied", by: staff) }.to raise_error(ArgumentError, 'unknown resolution "applied"')
      expect(payment.reload.status).to eq("held")
    end
  end

  describe "#mark_applied!" do
    it "applies a held payment for the user who assigned the rental, and only that payment" do
      payment = create(:locker_payment, :held)
      other = create(:locker_payment, :held)

      travel_to(moment) { expect(payment.mark_applied!(by: staff)).to be(true) }

      expect(payment).to have_attributes(status: "applied", resolved_by_id: staff.id, resolved_at: moment,
                                         updated_at: moment)
      expect(other.reload.status).to eq("held")
      expect(payment.mark_applied!(by: staff)).to be(false)
    end

    it "applies without a user, and leaves a payment that is not held alone" do
      held = create(:locker_payment, :held)
      refunded = create(:locker_payment, :held).tap { |payment| payment.resolve!("refunded", by: staff) }

      expect(held.mark_applied!(by: nil)).to be(true)
      expect(held.reload.resolved_by_id).to be_nil
      expect(refunded.mark_applied!(by: staff)).to be(false)
      expect(refunded.reload.status).to eq("refunded")
    end
  end

  describe "#reverse_voided!" do
    it "reverses only that payment, once, at the time it was voided, leaving its status" do
      payment = create(:locker_payment)
      other = create(:locker_payment)

      travel_to(moment) { expect(payment.reverse_voided!).to be(true) }

      expect(payment.reload).to have_attributes(status: "applied", reversed_at: moment, updated_at: moment)
      expect(other.reload.reversed_at).to be_nil
      expect(payment.reverse_voided!).to be(false)
    end
  end

  describe "#record_in_ledger" do
    it "writes the entry for the payment's amount and links it, and gives the same entry again" do
      payment = create(:locker_payment, amount: BigDecimal("42.50"))

      entry = payment.record_in_ledger

      expect(entry).to have_attributes(provider_ref: payment.shopify_order_id, kind: "payment",
                                       amount: BigDecimal("42.50"))
      expect(payment.reload.ledger_entry_id).to eq(entry.id)
      expect(payment.record_in_ledger).to eq(entry)
    end

    it "links nothing, and answers nil, when another payment already holds the entry" do
      payment = create(:locker_payment, amount: 10)
      entry = PaymentLedgerEntry.record_payment(provider: Payments::ShopifyAdapter::PROVIDER,
                                                provider_ref: payment.shopify_order_id, amount: 10)
      create(:locker_payment, amount: 10).update_columns(ledger_entry_id: entry.id)

      expect(payment.record_in_ledger).to be_nil
      expect(payment.ledger_entry_id).to be_nil
      expect(payment.reload.ledger_entry_id).to be_nil
    end

    it "keeps the loaded record in step with the stored one once it links the entry" do
      payment = create(:locker_payment, amount: 10)
      entry = PaymentLedgerEntry.record_payment(provider: Payments::ShopifyAdapter::PROVIDER,
                                                provider_ref: payment.shopify_order_id, amount: 10)

      expect(payment.record_in_ledger).to eq(entry)

      expect(payment.ledger_entry_id).to eq(entry.id)
      expect(payment).not_to be_changed
    end

    it "does not link again a payment whose row was linked to another entry after it was loaded" do
      payment = create(:locker_payment, amount: 10)
      other_entry = PaymentLedgerEntry.record_payment(provider: Payments::ShopifyAdapter::PROVIDER,
                                                      provider_ref: "#{payment.shopify_order_id}-other", amount: 10)
      described_class.where(id: payment.id).update_all(ledger_entry_id: other_entry.id)

      expect(payment.record_in_ledger).to be_nil

      expect(payment.ledger_entry_id).to be_nil
      expect(described_class.where(id: payment.id).pick(:ledger_entry_id)).to eq(other_entry.id)
    end
  end
end
