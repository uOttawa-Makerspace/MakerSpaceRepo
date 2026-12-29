# frozen_string_literal: true

require "rails_helper"

RSpec.describe PaymentLedgerEntry do
  def entry(**attrs)
    described_class.new(provider: "shopify", provider_ref: "1001", amount: "25.00", kind: "payment", **attrs)
  end

  let(:payment) { entry.tap(&:save!) }

  it "saves a payment, and a reversal pointing at it with the same provider ref" do
    reversal = entry(kind: "reversal", reversed_entry: payment)

    expect(reversal.save).to be(true)
    expect(reversal.reload.reversed_entry).to eq(payment)
  end

  it "needs a provider, a provider ref and a known kind, and no negative amount" do
    record = described_class.new(kind: "refund", amount: "-1")

    expect(record).not_to be_valid
    expect(record.errors.attribute_names).to include(:provider, :provider_ref, :kind, :amount)
    expect(entry(amount: nil)).to be_valid
  end

  it "allows one payment per provider ref" do
    payment

    expect(entry).not_to be_valid
    expect(entry(provider: "other")).to be_valid
  end

  it "gives a reversal exactly one payment, and a payment none" do
    expect(entry(kind: "reversal")).not_to be_valid
    expect(entry(provider_ref: "1002", reversed_entry: payment)).not_to be_valid

    entry(kind: "reversal", reversed_entry: payment).save!
    expect(entry(kind: "reversal", reversed_entry: payment)).not_to be_valid
  end

  it "refuses a reversal of a reversal, or of a payment with another provider ref" do
    reversal = entry(kind: "reversal", reversed_entry: payment).tap(&:save!)
    other = entry(provider_ref: "1002").tap(&:save!)

    expect(entry(kind: "reversal", reversed_entry: reversal)).not_to be_valid
    expect(entry(kind: "reversal", provider_ref: "1001", reversed_entry: other).tap(&:validate).errors.attribute_names).to include(:reversed_entry)
    expect(entry(kind: "reversal", provider: "other", reversed_entry: other, provider_ref: "1002")).not_to be_valid
  end

  it "is refused by the database when a reversal's provider ref differs from its payment's" do
    mismatched = entry(kind: "reversal", provider_ref: "1002", reversed_entry: payment)

    expect { mismatched.save!(validate: false) }.to raise_error(ActiveRecord::InvalidForeignKey)
  end

  it "cannot change or remove a saved entry" do
    expect { payment.update!(amount: "1.00") }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { payment.destroy }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it "is refused by the database when changed or removed around the model" do
    id = payment.id

    expect { described_class.transaction(requires_new: true) { described_class.where(id: id).update_all(amount: 0) } }
      .to raise_error(ActiveRecord::StatementInvalid, /append-only: UPDATE refused/)
    expect { described_class.transaction(requires_new: true) { described_class.where(id: id).delete_all } }
      .to raise_error(ActiveRecord::StatementInvalid, /append-only: DELETE refused/)
    expect(described_class.find(id).amount).to eq(BigDecimal("25.00"))
  end

  describe ".record_payment" do
    it "writes a payment with what the provider reported and returns it" do
      written = described_class.record_payment(provider: "shopify", provider_ref: "1001", amount: "25.00")

      expect(written).to have_attributes(kind: "payment", provider: "shopify", provider_ref: "1001",
                                         amount: BigDecimal("25.00"), reversed_entry_id: nil)
      expect(written).to be_persisted
    end

    it "returns the entry already there for a repeated write, which keeps its amount" do
      first = described_class.record_payment(provider: "shopify", provider_ref: "1001", amount: "25.00")
      other = described_class.record_payment(provider: "other", provider_ref: "1001", amount: "5.00")

      again = described_class.record_payment(provider: "other", provider_ref: "1001", amount: "99.00")

      expect(again).to eq(other)
      expect(again.amount).to eq(BigDecimal("5.00"))
      expect(described_class.pluck(:id)).to contain_exactly(first.id, other.id)
    end

    it "returns the payment of that provider and that provider ref, never another one" do
      pairs = [%w[aaa 2], %w[aaa 1], %w[shopify 1], %w[shopify 2]]
      record_all = lambda do
        pairs.map do |provider, ref|
          described_class.record_payment(provider: provider, provider_ref: ref, amount: "1.00")
        end
      end
      record_all.call

      again = record_all.call

      expect(again.map { |paid| [paid.provider, paid.provider_ref] }).to eq(pairs)
    end
  end

  describe ".record_reversal" do
    it "writes one reversal of the payment with its provider, provider ref and amount, however often it is called" do
      paid = entry(provider: "other", provider_ref: "7", amount: "12.50").tap(&:save!)

      2.times { described_class.record_reversal(paid) }

      expect(described_class.reversal.sole).to have_attributes(provider: "other", provider_ref: "7",
                                                               amount: BigDecimal("12.50"), reversed_entry_id: paid.id)
    end
  end

  describe "an entry marked read only" do
    it "is false for a new entry and true for one marked read only before it is saved" do
      record = entry

      expect(record.readonly?).to be(false)
      record.readonly!
      expect(record.readonly?).to be(true)
      expect { record.save! }.to raise_error(ActiveRecord::ReadOnlyRecord)
    end
  end

  describe "a reversal against its payment" do
    it "calls the reversed entry invalid when the two differ, and accepts a payment that matches" do
      paid = entry.tap(&:save!)
      mismatched = entry(kind: "reversal", provider_ref: "1002", reversed_entry: paid)

      expect(mismatched).not_to be_valid
      expect(mismatched.errors.of_kind?(:reversed_entry, :invalid)).to be(true)
      expect(entry(kind: "reversal", reversed_entry: paid)).to be_valid
    end
  end
end
