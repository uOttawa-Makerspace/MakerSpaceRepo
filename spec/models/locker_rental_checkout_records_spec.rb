# frozen_string_literal: true

require "rails_helper"

# The rental's payment checkout records, method by method: which record each step touches and what it leaves.
RSpec.describe LockerRental::CheckoutRecords, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:moment) { Time.utc(2026, 10, 20, 12, 0, 0) }
  let(:gid) { "gid://shopify/DraftOrder/1" }
  let(:other_gid) { "gid://shopify/DraftOrder/2" }
  let(:rental) { create(:locker_rental, :await_payment) }
  let(:term) { rental.owned_until.to_date }

  def record(owner = rental, provider_id: gid, status: "open", provider: "shopify", **columns)
    columns[:cleanup_queued_at] ||= moment if columns[:cleanup_status]
    PaymentCheckout.create!(reference: owner, provider: provider, provider_id: provider_id, status: status,
                            term: Date.new(2026, 1, 1), **columns)
  end

  def stored(checkout) = PaymentCheckout.find(checkout.id)

  describe "finding a checkout's draft", mutant_expression: "LockerRental::CheckoutRecords#checkout_draft_id_of" do
    it "gives the draft of this rental's checkout with that id, and of no other" do
      old = record(status: "void", provider_id: other_gid)
      current = record

      expect(rental.checkout_draft_id_of(current.id)).to eq(gid)
      expect(rental.checkout_draft_id_of(old.id)).to eq(other_gid)
      expect(rental.checkout_draft_id_of(current.id + 1000)).to be_nil
    end

    it "gives nothing for another rental's checkout, another provider's, or a claim without a draft" do
      foreign = record(create(:locker_rental, :await_payment), provider_id: other_gid)
      elsewhere = record(status: "void", provider: "elsewhere")
      claim = record(provider_id: nil)

      expect([foreign, elsewhere, claim].map { |checkout| rental.checkout_draft_id_of(checkout.id) }).to all(be_nil)
    end
  end

  describe "a draft Shopify settles",
           mutant_expression: ["LockerRental::CheckoutRecords#checkout_records_of",
                               "LockerRental::CheckoutRecords#void_checkout_record",
                               "LockerRental::CheckoutRecords#pay_checkout_record"] do
    { void_checkout_record: "void", pay_checkout_record: "paid" }.each do |step, status|
      it "#{step} marks the open checkout of that draft #{status}, and says when" do
        checkout = record

        travel_to(moment) { rental.public_send(step, gid) }

        expect(stored(checkout)).to have_attributes(status: status, updated_at: moment)
      end

      it "#{step} leaves another draft's checkout, a closed one and another provider's as they are" do
        other = record(provider_id: other_gid)
        rental.public_send(step, gid)
        expect(stored(other).status).to eq("open")

        other.destroy!
        closed = record(status: status == "void" ? "paid" : "void")
        elsewhere = record(provider: "elsewhere")
        rental.public_send(step, gid)

        expect(stored(closed).status).not_to eq(status)
        expect(stored(elsewhere).status).to eq("open")
      end
    end
  end

  describe "an applied payment",
           mutant_expression: ["LockerRental::CheckoutRecords#record_checkout_paid",
                               "LockerRental::CheckoutRecords#named_draft_checkouts",
                               "LockerRental::CheckoutRecords#stored_draft_open_checkouts",
                               "LockerRental::CheckoutRecords#pay_checkouts",
                               "LockerRental::CheckoutRecords#checkout_records_of",
                               "LockerRental::CheckoutRecords#checkout_term"] do
    it "pays the checkout of the draft it names, voided or not, for the term the rental ends" do
      named = record(status: "void", cleanup_status: "pending")
      other = record(provider_id: other_gid)
      rental.update_column(:shopify_draft_order_id, other_gid)

      travel_to(moment) { rental.record_checkout_paid(gid) }

      expect(stored(named)).to have_attributes(status: "paid", cleanup_status: "paid", term: term, updated_at: moment)
      expect(stored(other).status).to eq("open")
    end

    it "leaves a draft whose removal is done, and another rental's checkout" do
      deleted = record(status: "void", cleanup_status: "deleted")
      foreign = record(create(:locker_rental, :await_payment), provider_id: other_gid)

      rental.record_checkout_paid(gid)
      rental.record_checkout_paid(other_gid)

      expect([stored(deleted).status, stored(foreign).status]).to eq(%w[void open])
    end

    it "with no draft named, pays the open checkout of the draft the row stores now" do
      create(:locker_rental, :await_payment).update_column(:shopify_draft_order_id, other_gid)
      checkout = record
      stale = LockerRental.find(rental.id)
      rental.update_column(:shopify_draft_order_id, gid)

      stale.record_checkout_paid

      expect(stored(checkout)).to have_attributes(status: "paid", term: term)
    end

    it "with no draft named and none stored, pays nothing" do
      claim = record(provider_id: nil)
      foreign = record(create(:locker_rental, :await_payment))

      rental.record_checkout_paid

      expect([stored(claim).status, stored(foreign).status]).to eq(%w[open open])
    end

    it "with no draft named, leaves the stored draft's voided checkout voided" do
      rental.update_column(:shopify_draft_order_id, gid)
      voided = record(status: "void")

      rental.record_checkout_paid

      expect(stored(voided).status).to eq("void")
    end

    it "keeps the checkout's own term for a rental with no end date" do
      indefinite = create(:locker_rental, :active, owned_until: nil, indefinite: "1")
      checkout = record(indefinite)

      indefinite.record_checkout_paid(gid)

      expect(stored(checkout)).to have_attributes(status: "paid", term: Date.new(2026, 1, 1))
    end
  end

  describe "a held payment",
           mutant_expression: ["LockerRental::CheckoutRecords#record_held_checkout_paid",
                               "LockerRental::CheckoutRecords#named_draft_checkouts",
                               "LockerRental::CheckoutRecords#pay_checkouts",
                               "LockerRental::CheckoutRecords#checkout_records_of"] do
    it "pays the checkout of the draft it names and keeps that checkout's term" do
      named = record(status: "void")
      other = record(provider_id: other_gid)

      travel_to(moment) { rental.record_held_checkout_paid(gid) }

      expect(stored(named)).to have_attributes(status: "paid", term: Date.new(2026, 1, 1), updated_at: moment)
      expect(stored(other).status).to eq("open")
    end

    it "leaves a draft whose removal is done, and another provider's" do
      gone = record(status: "void", cleanup_status: "gone")
      elsewhere = record(status: "void", provider: "elsewhere")

      rental.record_held_checkout_paid(gid)

      expect([stored(gone).status, stored(elsewhere).status]).to eq(%w[void void])
    end
  end

  describe "a payment through a voided checkout",
           mutant_expression: "LockerRental::CheckoutRecords#voided_checkout?" do
    def pay(**opts) = rental.record_payment(shopify_order_id: "v-1", **opts)

    it "is held" do
      record(provider_id: other_gid, status: "open")
      record(status: "void")

      expect(pay(draft_gid: gid)).to have_attributes(status: "held", hold_reason: "checkout_void")
    end

    it "is held even when the checkout was marked paid since its removal was queued" do
      record(status: "paid", cleanup_status: "paid")

      expect(pay(draft_gid: gid).hold_reason).to eq("checkout_void")
    end

    it "is not what a payment through the open checkout is, though another draft was voided" do
      record(status: "void", provider_id: other_gid)
      record

      expect(pay(draft_gid: gid)).to be_applied
    end

    it "is not what a payment naming no draft is, though a claim was voided" do
      record(status: "void", provider_id: nil)

      expect(pay).to be_applied
    end
  end

  describe "recording the stored draft",
           mutant_expression: ["LockerRental::CheckoutRecords#open_checkout_record",
                               "LockerRental::CheckoutRecords#void_unrecorded_payable_draft",
                               "LockerRental::CheckoutRecords#checkout_term"] do
    def checkouts
      PaymentCheckout.where(reference: rental).order(:id).pluck(:provider_id, :status, :cleanup_status, :term)
    end

    it "opens a checkout for the rental's term, voiding the one open for another draft and queueing its removal" do
      old = record(provider_id: other_gid)

      travel_to(moment) { expect(rental.open_checkout_record(gid)).to be(true) }

      expect(stored(old)).to have_attributes(status: "void", cleanup_status: "pending", cleanup_queued_at: moment)
      expect(checkouts.last).to eq([gid, "open", nil, term])
    end

    it "voids a claim that has no draft, with nothing to remove" do
      claim = record(provider_id: nil)

      rental.open_checkout_record(gid)

      expect(stored(claim)).to have_attributes(status: "void", cleanup_status: nil)
      expect(checkouts.last).to eq([gid, "open", nil, term])
    end

    it "keeps the checkout already open for that draft, and leaves closed ones closed" do
      paid = record(provider_id: other_gid, status: "paid")
      open = record

      expect(rental.open_checkout_record(gid)).to be(false)

      expect([stored(open).status, stored(paid).status]).to eq(%w[open paid])
    end

    it "records a draft nobody may pay as void and queued, voiding only the open checkout" do
      paid = record(provider_id: "gid://shopify/DraftOrder/paid", status: "paid")
      open = record(provider_id: other_gid)

      travel_to(moment) { rental.void_unrecorded_payable_draft(gid) }

      expect([stored(paid).status, stored(open).status]).to eq(%w[paid void])
      expect(PaymentCheckout.find_by!(provider_id: gid))
        .to have_attributes(status: "void", cleanup_status: "pending", cleanup_queued_at: moment, term: term)
    end
  end

  describe "a save that leaves awaiting payment",
           mutant_expression: ["LockerRental::CheckoutRecords#checkout_unpayable?",
                               "LockerRental::CheckoutRecords#left_await_payment?",
                               "LockerRental::CheckoutRecords#void_unpayable_checkouts"] do
    let(:staff) { create(:user, :staff) }

    def status_after(of, **changes)
      checkout = record(of)
      of.update!(decided_by: staff, **changes)
      of.void_unpayable_checkouts
      stored(checkout).status
    end

    %i[cancelled active reviewing].each do |state|
      it "voids the open checkout when the rental becomes #{state}" do
        expect(status_after(rental, state: state)).to eq("void")
      end
    end

    it "voids it when an active rental starts a new term" do
      expect(status_after(create(:locker_rental, :active), state: :await_payment)).to eq("void")
    end

    it "leaves a paid checkout paid" do
      paid = record(provider_id: other_gid, status: "paid")

      expect(status_after(rental, state: :cancelled)).to eq("void")
      expect(stored(paid).status).to eq("paid")
    end

    it "keeps it when the state does not change" do
      expect(status_after(rental, staff_notes: "note")).to eq("open")
    end

    it "keeps it on a save that does not leave awaiting payment or start a term" do
      reviewing = create(:locker_rental, locker: create(:locker), owned_until: 30.days.from_now)

      expect(status_after(reviewing, state: :await_payment)).to eq("open")
    end
  end

  describe "the pay link",
           mutant_expression: ["LockerRental::CheckoutRecords#adopt_unrecorded_draft",
                               "LockerRental::CheckoutRecords#unrecorded_draft?",
                               "LockerRental::CheckoutRecords#claim_checkout",
                               "LockerRental::CheckoutRecords#take_draft",
                               "LockerRental::CheckoutRecords#open_checkout_record",
                               "LockerRental::CheckoutRecords#checkout_term",
                               "LockerRental::CheckoutRecords#checkout_draft_id",
                               "LockerRental::CheckoutRecords#draft_claimed_checkout",
                               "LockerRental::CheckoutRecords#open_checkout",
                               "LockerRental::CheckoutRecords#open_unrecorded_draft"] do
    let(:url) { "https://shop.example.test/invoices/stored" }
    let(:new_url) { "https://shop.example.test/invoices/new" }
    let!(:fake) do
      stub_shopify_admin!.tap do |f|
        f.draft_id = other_gid
        f.invoice_urls.merge!(gid => url, other_gid => new_url)
      end
    end

    def checkouts = PaymentCheckout.where(reference: rental).order(:id).pluck(:provider_id, :status, :term)

    def lookups = fake.calls.count { |call| call[:query].include?("paymentsOpenCheckout") }

    # What another request does while Shopify is making this one's draft.
    def meanwhile(&block)
      fake.on_query = ->(query, _) { block.call if query.include?("draftOrderCreate") }
    end

    it "claims a checkout for the term, drafts it, and keeps the draft on the claim and the rental" do
      rental
      travel_to(moment) { expect(rental.checkout_link).to eq(new_url) }

      expect(checkouts).to eq([[other_gid, "open", term]])
      expect(rental.reload.shopify_draft_order_id).to eq(other_gid)
      claim = PaymentCheckout.find_by!(reference: rental)
      expect(claim.updated_at).to eq(moment)
      expect(fake.deleted_ids).to eq([])
      expect(lookups).to eq(0) # a claim made just now has no draft to look for
      create = fake.calls.find { |call| call[:query].include?("draftOrderCreate") }
      expect(create[:variables].dig(:input, :lineItems, 0, :title)).to eq("TEST locker on #{Rails.env} environment.")
      expect(fake.created_tags(other_gid))
        .to include("locker_rental:#{rental.id}", Payments::ShopifyAdapter.checkout_tag(claim.id))
    end

    it "gives a claim left by an earlier attempt the open draft tagged with it" do
      claim = record(provider_id: nil)
      tags = [Payments::ShopifyAdapter.checkout_tag(claim.id)]
      fake.draft_pages = [[{ "id" => gid, "status" => "OPEN", "tags" => tags }]]

      expect(rental.checkout_link).to eq(url)

      expect([stored(claim).provider_id, stored(claim).status]).to eq([gid, "open"])
      expect(fake.created_ids).to eq([])
    end

    %w[recorded unrecorded].each do |kind|
      it "drafts anew when Shopify no longer has the stored draft, #{kind}" do
        rental.update_column(:shopify_draft_order_id, gid)
        record if kind == "recorded"
        fake.missing_ids << gid

        expect(rental.checkout_link).to eq(new_url)

        expect(rental.reload.shopify_draft_order_id).to eq(other_gid)
      end
    end

    it "opens no checkout when the rental was cancelled since it was loaded" do
      rental.update_column(:shopify_draft_order_id, gid)
      loaded = LockerRental.find(rental.id)
      LockerRental.where(id: rental.id).update_all(state: "cancelled")
      reports = []
      allow(Rails.error).to receive(:report) { |error, **| reports << error }

      expect(loaded.checkout_link).to be_nil

      expect(checkouts).to eq([])
      expect(reports).to eq([])
    end

    it "never serves a voided checkout's draft" do
      record(status: "void")

      expect(rental.checkout_link).to eq(new_url)
    end

    it "claims nothing when the rental is cancelled while a gone draft is looked up" do
      rental.update_column(:shopify_draft_order_id, gid)
      fake.missing_ids << gid
      fake.on_query = ->(*) { LockerRental.where(id: rental.id).update_all(state: "cancelled") }

      expect(rental.checkout_link).to be_nil

      expect(checkouts.map { |_, status, _| status }).to eq(["void"])
      expect(fake.created_ids).to eq([])
    end

    it "keeps the draft another request gave the claim first, and serves it" do
      rental
      meanwhile { PaymentCheckout.where(reference: rental).update_all(provider_id: gid) }

      expect(rental.checkout_link).to eq(url)

      expect(checkouts).to eq([[gid, "open", term]])
      expect(fake.deleted_ids).to eq([other_gid])
    end

    # Records that say nothing about this rental's stored draft.
    {
      "another rental's checkout" => -> { record(create(:locker_rental, :await_payment), provider_id: "gid://x/9") },
      "another provider's record of the same id" => lambda {
        record(create(:locker_rental, :await_payment), provider: "elsewhere")
      }
    }.each do |what, existing|
      it "opens the checkout of a stored draft and serves it, beside #{what}" do
        rental.update_column(:shopify_draft_order_id, gid)
        instance_exec(&existing)

        expect(rental.checkout_link).to eq(url)

        expect(checkouts).to eq([[gid, "open", term]])
        expect(fake.created_ids).to eq([])
      end
    end

    it "deletes the draft when the claim was voided while Shopify made it" do
      rental
      meanwhile { PaymentCheckout.where(reference: rental).update_all(status: "void") }

      expect(rental.checkout_link).to be_nil

      expect(checkouts).to eq([[nil, "void", term]])
      expect(rental.reload.shopify_draft_order_id).to be_nil
      expect(fake.deleted_ids).to eq([other_gid])
    end

    it "does not give the draft to a newer claim that replaced this one" do
      rental
      meanwhile do
        PaymentCheckout.where(reference: rental).update_all(status: "void")
        record(provider_id: nil)
      end

      rental.checkout_link

      expect(checkouts.map { |id, status, _| [id, status] }).to eq([[nil, "void"], [nil, "open"]])
      expect(fake.deleted_ids).to eq([other_gid])
    end

    it "voids the claim, saying when, and deletes the draft when the rental moved on meanwhile" do
      rental
      meanwhile do
        travel_to(moment)
        LockerRental.where(id: rental.id).update_all(state: "cancelled")
      end

      expect(rental.checkout_link).to be_nil

      expect(checkouts).to eq([[nil, "void", term]])
      expect(PaymentCheckout.find_by!(reference: rental).updated_at).to eq(moment)
      expect(fake.deleted_ids).to eq([other_gid])
    end

    it "leaves another request's drafted checkout open when this one may no longer take its draft" do
      rental
      meanwhile do
        PaymentCheckout.where(reference: rental).update_all(provider_id: gid)
        LockerPayment.create!(locker_rental: rental, shopify_order_id: "h-1", status: "held",
                              hold_reason: "rental_cancelled", paid_at: moment)
      end

      rental.checkout_link

      expect(checkouts).to eq([[gid, "open", term]])
      expect(fake.deleted_ids).to eq([other_gid])
    end
  end
end
