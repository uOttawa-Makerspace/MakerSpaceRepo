# frozen_string_literal: true

require "rails_helper"

RSpec.describe PaymentCheckout do
  let(:rental) { create(:locker_rental, :await_payment) }

  def checkout(**attrs)
    described_class.new(reference: rental, provider: "shopify", provider_id: "gid://shopify/DraftOrder/1", **attrs)
  end

  it "starts open and saves with its reference, provider and provider id" do
    record = checkout(term: Date.new(2026, 12, 31))

    expect(record.save).to be(true)
    expect(record.reload).to have_attributes(status: "open", reference: rental, term: Date.new(2026, 12, 31))
  end

  it "needs a reference, a provider and a known status" do
    record = described_class.new(status: "gone")

    expect(record).not_to be_valid
    expect(record.errors.attribute_names).to include(:reference, :provider, :status)
  end

  it "needs a provider id only once paid (a claim has none yet)" do
    claim = checkout(provider_id: nil)
    expect(claim).to be_valid
    claim.status = "paid"
    expect(claim).not_to be_valid
    expect(claim.errors.attribute_names).to eq([:provider_id])
  end

  it "allows one row per provider id" do
    checkout(status: "paid").save!

    expect(checkout(reference: create(:locker_rental, :await_payment))).not_to be_valid
  end

  it "allows one open checkout per reference, next to any number of paid or void ones" do
    checkout(status: "paid").save!
    checkout(provider_id: "gid://shopify/DraftOrder/2", status: "void").save!
    checkout(provider_id: "gid://shopify/DraftOrder/3").save!

    expect(checkout(provider_id: "gid://shopify/DraftOrder/4")).not_to be_valid
    expect(checkout(provider_id: "gid://shopify/DraftOrder/4", status: "void")).to be_valid
  end

  it "refuses a second open checkout in the database too" do
    checkout.save!
    second = checkout(provider_id: "gid://shopify/DraftOrder/2")

    expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  # A voided checkout whose draft is queued for removal.
  def queued(number, **attrs)
    checkout(provider_id: "gid://shopify/DraftOrder/#{number}", status: "void", cleanup_status: "pending",
             cleanup_queued_at: 1.day.ago, **attrs).tap(&:save!)
  end

  describe "#claim_cleanup" do
    include ActiveSupport::Testing::TimeHelpers

    around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

    it "takes its own queued removal once per lease, stamped with the current time" do
      mine = queued(1)
      other = queued(2)

      expect(mine.claim_cleanup).to be(true)
      expect(mine.reload.cleanup_attempted_at).to eq(Time.current)
      expect(other.reload.cleanup_attempted_at).to be_nil
      expect(mine.claim_cleanup).to be(false)
    end

    it "takes it again from the time the lease has run out, at the time it is given" do
      record = queued(1, cleanup_attempted_at: Time.current)
      ran_out = Time.current + PaymentCheckout::CLEANUP_LEASE

      expect(record.claim_cleanup(ran_out - 1.second)).to be(false)
      expect(record.claim_cleanup(ran_out)).to be(true)
      expect(record.reload.cleanup_attempted_at).to eq(ran_out)
    end
  end

  describe "#record_cleanup" do
    include ActiveSupport::Testing::TimeHelpers

    around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

    it "records the outcome on its own row and on the instance, leaving a voided checkout void" do
      mine = queued(1, updated_at: 1.day.ago)
      other = queued(2)

      expect(mine.record_cleanup("deleted")).to be(true)
      expect(mine).to have_attributes(cleanup_status: "deleted", status: "void", updated_at: Time.current)
      expect(mine.reload).to have_attributes(cleanup_status: "deleted", status: "void", updated_at: Time.current)
      expect(other.reload).to have_attributes(cleanup_status: "pending", status: "void")
    end

    it "marks the checkout paid when the draft was found paid" do
      record = queued(1)

      expect(record.record_cleanup("paid")).to be(true)
      expect(record.reload).to have_attributes(cleanup_status: "paid", status: "paid")
    end

    it "records nothing once the removal is no longer queued" do
      record = queued(1)
      record.record_cleanup("gone")

      expect(record.record_cleanup("paid")).to be(false)
      expect(record.reload).to have_attributes(cleanup_status: "gone", status: "void")
    end
  end
end
