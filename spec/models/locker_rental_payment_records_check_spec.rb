# frozen_string_literal: true

require "rails_helper"

RSpec.describe LockerRental::PaymentRecordsCheck, type: :model do
  let(:adapter) { instance_double(Payments::ShopifyAdapter) }
  let(:reports) { [] }

  before { allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] } }

  def run = described_class.run(adapter: adapter)

  def reported
    reports.to_h { |error, opts| [opts.dig(:context, :check), opts.dig(:context, :ids)] }
  end

  def stored_draft(rental, gid)
    rental.transaction do
      rental.update_column(:shopify_draft_order_id, gid)
      rental.open_checkout_record(gid)
    end
    rental
  end

  def paid_rental(order_id)
    rental = create(:locker_rental, :await_payment)
    stored_draft(rental, "gid://shopify/DraftOrder/#{order_id}")
    rental.record_payment(shopify_order_id: order_id, amount: "5.00")
    rental
  end

  it "reports nothing and asks Shopify nothing when the records match" do
    paid_rental("1")
    stored_draft(create(:locker_rental, :await_payment), "gid://shopify/DraftOrder/2")
    refunded = paid_rental("3").tap { |r| r.update!(state: :cancelled) }.locker_payments.first
    LockerPayment.where(id: refunded.id).update_all(status: "held", hold_reason: "rental_cancelled", resolved_at: nil)
    refunded.reload.resolve!("refunded", by: create(:user, :staff))
    paid_rental("4").locker_payments.first.reverse_voided! # a cash payment Shopify voided: reversed, still applied

    expect(run).to be_empty
    expect(reports).to be_empty
  end

  it "reports each planted difference once, with ids only" do
    missing = create(:locker_rental, :await_payment).tap { |r| r.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/10") }
    open_on_active = paid_rental("11")
    differs = PaymentCheckout.find_by!(reference: open_on_active)
    differs.update_column(:status, "open")
    stray = PaymentCheckout.create!(reference: create(:locker_rental), provider: "shopify", provider_id: "gid://shopify/DraftOrder/12")
    unlinked = paid_rental("13").locker_payments.first.tap { |p| p.update_column(:ledger_entry_id, nil) }
    other_amount = paid_rental("14").locker_payments.first.tap { |p| p.update_column(:amount, BigDecimal("9.00")) }
    not_reversed = paid_rental("15").locker_payments.first.tap { |p| p.update_columns(status: "refunded") }
    no_entry = paid_rental("16").locker_payments.first.tap { |p| p.update_columns(reversed_at: Time.current) }

    run

    expect(reported).to eq(
      "checkout_missing" => [missing.id],
      "checkout_status_differs" => [differs.id],
      "open_checkout_not_stored" => [stray.id],
      "ledger_entry_missing" => [unlinked.id],
      "ledger_entry_differs" => [other_amount.id],
      "reversal_differs" => [not_reversed.id, no_entry.id]
    )
    error, opts = reports.first
    expect(error).to be_a(described_class::Difference)
    expect(error.message).to eq("locker payment records differ: checkout_missing")
    expect(opts).to eq(handled: true, severity: :error, context: { check: "checkout_missing", count: 1, ids: [missing.id] })
  end

  it "changes no old column and no checked row" do
    rental = create(:locker_rental, :await_payment).tap { |r| r.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/20") }
    payment = paid_rental("21").locker_payments.first.tap { |p| p.update_column(:ledger_entry_id, nil) }
    expect { run }.not_to(change { [rental.reload.attributes, payment.reload.attributes, PaymentCheckout.count, PaymentLedgerEntry.count] })
  end

  describe "an open checkout of the stored draft of a rental its data does not settle" do
    def open_stored(rental, number)
      gid = "gid://shopify/DraftOrder/#{number}"
      rental.update_column(:shopify_draft_order_id, gid)
      PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: gid, status: :open)
    end

    it "is reported for an active rental without a paid_at, a cancelled one and one in review, and nothing changes" do
      active = open_stored(create(:locker_rental, :active), 60)
      cancelled = open_stored(create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) }, 61)
      reviewing = open_stored(create(:locker_rental), 62)

      expect { run }.not_to(change { PaymentCheckout.order(:id).map(&:attributes) })
      expect(reported).to eq("open_checkout_not_awaiting" => [active.id, cancelled.id, reviewing.id])
    end

    it "is not reported while the rental awaits payment" do
      open_stored(create(:locker_rental, :await_payment), 63)
      expect(run).to be_empty
    end
  end

  describe "a claim that never got a draft" do
    include ActiveSupport::Testing::TimeHelpers

    it "is reported from exactly a day old, not a second before" do
      freeze_time do
        claim = ->(age) { PaymentCheckout.create!(reference: create(:locker_rental, :await_payment), provider: "shopify", created_at: age.ago) }
        at_boundary = claim.call(1.day)
        younger = claim.call(1.day - 1.second)

        run
        expect(reported).to eq("stale_claim" => [at_boundary.id])
        expect(younger.reload.status).to eq("open")
      end
    end

    it "is reported once it is older than a day, even when its rental stores no draft" do
      rental = create(:locker_rental, :await_payment)
      claim = travel_to(25.hours.ago) { PaymentCheckout.create!(reference: rental, provider: "shopify") }
      fresh = PaymentCheckout.create!(reference: create(:locker_rental, :await_payment), provider: "shopify")
      PaymentCheckout.create!(reference: create(:locker_rental), provider: "shopify", status: :void, created_at: 2.days.ago)

      run
      expect(reported).to eq("stale_claim" => [claim.id])
      expect(fresh.reload.status).to eq("open")
    end
  end

  describe "a payment whose order names a draft the rental has no checkout record of" do
    def order!(order_id, draft_number, topic: "orders/paid")
      ProcessedOrder.create!(provider: "shopify", provider_ref: ProcessedOrder.ref_for(order_id, topic), topic: topic,
                             status: "applied", payload: { "id" => order_id.to_i, "draft_order_id" => draft_number })
    end

    it "is reported for an applied card or cash payment, and not when the draft has a checkout record or is not named" do
      unrecorded = paid_rental("41").locker_payments.first
      order!("41", 4100)
      cash = paid_rental("42").locker_payments.first
      order!("42", "4200", topic: "orders/fulfilled")
      order!("42", 4201) # the same order's card delivery names another draft: one id, once
      paid_rental("43").then { order!("43", 43) } # the draft the rental stored, which has its checkout record
      paid_rental("44").then { order!("44", nil) }
      held = paid_rental("45").locker_payments.first
      held.update_columns(status: "held", hold_reason: "already_paid", resolved_at: nil)
      order!("45", 4500)

      run
      expect(reported).to eq("paid_draft_without_checkout" => [unrecorded.id, cash.id])
    end

    it "is not reported once the order's payload is blanked, or when it names a blank draft id" do
      paid_rental("46")
      order!("46", 4600).update_column(:payload, {})
      paid_rental("47").then { order!("47", "") }
      paid_rental("48").then { order!("48", " ") }
      expect(run).to be_empty
    end
  end

  describe "a payment whose order's checkout tag names no checkout record of the rental with a draft" do
    let(:prefix) { Payments::ShopifyAdapter.checkout_tag_prefix }

    def tagged_order!(order_id, tags, topic: "orders/paid")
      ProcessedOrder.create!(provider: "shopify", provider_ref: ProcessedOrder.ref_for(order_id, topic), topic: topic,
                             status: "applied", payload: { "id" => order_id.to_i, "tags" => tags })
    end

    def own_checkout(rental) = PaymentCheckout.find_by!(reference: rental)

    it "is reported for the tags Shopify sends as a string or an array, and not for the rental's own checkout" do
      other = paid_rental("50")
      unrecorded = paid_rental("51").locker_payments.first
      tagged_order!("51", "#{LockerRental.draft_order_operating_tag}, locker_rental:1, #{prefix}#{own_checkout(other).id}")
      cash = paid_rental("52").locker_payments.first
      tagged_order!("52", ["#{prefix}987654321987654321987"], topic: "orders/fulfilled")
      own = paid_rental("53")
      tagged_order!("53", " #{prefix}#{own_checkout(own).id} ,other")
      claim = paid_rental("54").locker_payments.first
      claim_id = PaymentCheckout.create!(reference: claim.locker_rental, provider: "shopify", status: :void).id
      tagged_order!("54", "#{prefix}#{claim_id}") # a checkout without a draft: nothing was paid through it

      run
      expect(reported).to eq("paid_draft_without_checkout" => [unrecorded.id, cash.id, claim.id])
    end

    it "is not reported for another environment's checkout tag, or tags with no checkout tag, or none" do
      paid_rental("55").then { tagged_order!("55", "makerepo_checkout_999999, makerepo_other_checkout_999999") }
      paid_rental("56").then { tagged_order!("56", "#{prefix}x, #{prefix}, x#{prefix}999999") }
      paid_rental("57").then { tagged_order!("57", nil) }
      paid_rental("58").then { tagged_order!("58", 7) }
      paid_rental("59").then { tagged_order!("59", []) }
      expect(run).to be_empty
    end
  end

  describe "a stored draft the rental's data does not settle",
    mutant_expression: ["LockerRental::CheckoutRecords#void_unrecorded_payable_draft",
                        "LockerRental::CheckoutRecords#open_checkout_record",
                        "LockerRental::PaymentRecordsCheck"] do
    let(:gid) { "gid://shopify/DraftOrder/30" }
    let(:rental) { create(:locker_rental, :active).tap { |r| r.update_column(:shopify_draft_order_id, gid) } }

    { paid: ["paid", nil], open: ["void", "pending"], gone: ["void", nil] }.each do |answer, (status, cleanup)|
      it "is recorded #{status}#{' and queued for removal' if cleanup} when Shopify answers #{answer}" do
        allow(adapter).to receive(:checkout_status).with(gid).and_return(answer)
        rental
        expect(run).to be_empty
        expect(PaymentCheckout.where(reference: rental).pluck(:provider_id, :status, :term, :cleanup_status))
          .to eq([[gid, status, rental.owned_until.to_date, cleanup]])
        expect(rental.reload.shopify_draft_order_id).to eq(gid)
        expect { run }.not_to change(PaymentCheckout, :count) # recorded: not asked again
        expect(adapter).to have_received(:checkout_status).once
      end
    end

    it "is recorded void and queued after voiding the rental's other open checkout, and the run goes on to the next rental" do
      allow(adapter).to receive(:checkout_status).with(gid).and_return(:open)
      stray = PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: "gid://shopify/DraftOrder/35")
      later = create(:locker_rental, :active).tap { |r| r.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/36") }
      allow(adapter).to receive(:checkout_status).with("gid://shopify/DraftOrder/36").and_return(:paid)

      expect { run }.not_to raise_error
      expect(PaymentCheckout.where(reference: rental).order(:id).pluck(:provider_id, :status, :cleanup_status))
        .to eq([[stray.provider_id, "void", "pending"], [gid, "void", "pending"]])
      expect(PaymentCheckout.where(reference: later).pluck(:status)).to eq(%w[paid])
      expect(reported).to eq("open_checkout_not_stored" => [stray.id])
    end

    it "is reported unclear when Shopify answers open but another rental's checkout holds that draft" do
      allow(adapter).to receive(:checkout_status).with(gid) do
        PaymentCheckout.create!(reference: create(:locker_rental), provider: "shopify", provider_id: gid, status: :void)
        :open
      end
      rental
      expect { run }.not_to raise_error
      expect(reported).to eq("checkout_status_unclear" => [rental.id])
      expect(PaymentCheckout.where(reference: rental)).to be_empty
    end

    it "is reported, and not recorded, when Shopify's answer is unclear" do
      allow(adapter).to receive(:checkout_status).with(gid).and_return(:unknown)
      cancelled = create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) }
      cancelled.update_columns(shopify_draft_order_id: "gid://shopify/DraftOrder/31", owned_until: nil)
      allow(adapter).to receive(:checkout_status).with("gid://shopify/DraftOrder/31").and_return(:paid)
      rental
      run
      expect(reported).to eq("checkout_status_unclear" => [rental.id])
      expect(PaymentCheckout.where(reference: rental)).to be_empty
      expect(PaymentCheckout.where(reference: cancelled).pluck(:status, :term)).to eq([["paid", nil]])
    end

    it "is left for the next run when the rental changed after it was listed" do
      allow(adapter).to receive(:checkout_status).with(gid) do
        LockerRental.where(id: rental.id).update_all(shopify_draft_order_id: nil)
        :paid
      end
      rental
      expect(run).to be_empty
      expect(PaymentCheckout.count).to eq(0)
    end

    it "is left alone when the rental is gone after it was listed" do
      allow(adapter).to receive(:checkout_status).with(gid) do
        LockerRental.where(id: rental.id).delete_all
        :paid
      end
      rental
      expect(run).to be_empty
      expect(PaymentCheckout.count).to eq(0)
    end

    it "is reported when its checkout cannot be recorded" do
      allow(adapter).to receive(:checkout_status).with(gid) do
        PaymentCheckout.create!(reference: create(:locker_rental), provider: "shopify", provider_id: gid, status: :void)
        :paid
      end
      rental
      run
      expect(reported).to include("checkout_status_unclear" => [rental.id])
    end

    it "fails the run on a Shopify error only after the differences were reported" do
      allow(adapter).to receive(:checkout_status).with(gid).and_raise(Timeout::Error)
      missing = create(:locker_rental, :await_payment).tap { |r| r.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/34") }
      rental
      expect { run }.to raise_error(Timeout::Error)
      expect(reported).to eq("checkout_missing" => [missing.id])
      expect(PaymentCheckout.where(reference: rental)).to be_empty
    end

    it "is never asked of Shopify for a rental awaiting payment, or active with a paid_at" do
      create(:locker_rental, :await_payment).update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/32")
      create(:locker_rental, :active, paid_at: 1.day.ago).update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/33")
      run
      expect(reported.keys).to eq(%w[checkout_missing])
    end
  end

  def rental_storing(trait, gid, **attributes)
    create(:locker_rental, trait, **attributes).tap { |r| r.update_column(:shopify_draft_order_id, gid) }
  end

  it "returns every check it reported, the Shopify lookups' included" do
    missing = rental_storing(:await_payment, "gid://shopify/DraftOrder/70")
    unclear = rental_storing(:active, "gid://shopify/DraftOrder/71")
    allow(adapter).to receive(:checkout_status).and_return(:unknown)

    expect(run).to eq("checkout_missing" => [missing.id], "checkout_status_unclear" => [unclear.id])
  end

  it "names at most MAX_IDS ids in a report, and counts them all" do
    stub_const("#{described_class}::MAX_IDS", 1)
    first, second = Array.new(2) { |i| rental_storing(:await_payment, "gid://shopify/DraftOrder/7#{i + 2}") }

    expect(run).to eq("checkout_missing" => [first.id, second.id])
    expect(reports.first.last[:context]).to eq(check: "checkout_missing", count: 2, ids: [first.id])
  end

  describe "the stale claim check" do
    include ActiveSupport::Testing::TimeHelpers

    it "takes only open locker claims without a draft, lowest id first whatever order they were written in" do
      freeze_time do
        claim = lambda do |id|
          PaymentCheckout.create!(id: id, reference: create(:locker_rental, :await_payment), provider: "shopify",
                                  created_at: 2.days.ago)
        end
        low, high = reserve_ids(PaymentCheckout, 2)
        second = claim.call(high) # written first, with the higher id
        first = claim.call(low)
        PaymentCheckout.create!(reference: create(:membership), provider: "shopify", created_at: 2.days.ago)
        drafted = create(:locker_rental, :await_payment)
        stored_draft(drafted, "gid://shopify/DraftOrder/74")
        PaymentCheckout.where(reference: drafted).update_all(created_at: 2.days.ago)

        expect(run).to eq("stale_claim" => [first.id, second.id])
      end
    end
  end

  describe "recording a stored draft through Shopify",
    mutant_expression: ["LockerRental::CheckoutRecords#void_unrecorded_payable_draft",
                        "LockerRental::CheckoutRecords#open_checkout_record",
                        "LockerRental::PaymentRecordsCheck"] do
    let(:gid) { "gid://shopify/DraftOrder/80" }

    it "asks the Shopify adapter by default" do
      shopify = stub_shopify_admin!
      shopify.draft_statuses[gid] = "COMPLETED"
      rental = rental_storing(:active, gid)

      expect(described_class.run).to be_empty
      expect(PaymentCheckout.where(reference: rental).pluck(:provider_id, :status)).to eq([[gid, "paid"]])
    end

    it "records nothing for a rental that came to await payment while Shopify was asked" do
      rental = create(:locker_rental, :active).tap { |r| r.update_column(:shopify_draft_order_id, gid) }
      allow(adapter).to receive(:checkout_status).with(gid) do
        rental.update_column(:state, "await_payment")
        :paid
      end

      expect(run).to be_empty
      expect(PaymentCheckout.where(reference: rental)).to be_empty
    end

    it "records nothing for a draft the rental stopped storing while Shopify was asked" do
      rental = create(:locker_rental, :active).tap { |r| r.update_column(:shopify_draft_order_id, gid) }
      allow(adapter).to receive(:checkout_status).with(gid) do
        rental.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/81")
        :paid
      end

      expect(run).to be_empty
      expect(PaymentCheckout.where(provider_id: gid)).to be_empty
    end

    it "records the draft for the rental that still stores it, not for one that let it go meanwhile" do
      left = rental_storing(:active, gid)
      keeper = rental_storing(:active, gid).tap { |r| r.update_column(:state, "cancelled") }
      asked = 0
      allow(adapter).to receive(:checkout_status).with(gid) do
        left.update_column(:shopify_draft_order_id, nil) if (asked += 1) == 1
        :paid
      end

      expect(run).to be_empty
      expect(PaymentCheckout.where(provider_id: gid).pluck(:reference_id, :status)).to eq([[keeper.id, "paid"]])
    end

    it "reports the rentals it could not record in id order, whatever order they were written in" do
      low, high = reserve_ids(LockerRental, 2)
      second = rental_storing(:active, "gid://shopify/DraftOrder/83", id: high) # written first, with the higher id
      first = rental_storing(:active, "gid://shopify/DraftOrder/82", id: low)
      allow(adapter).to receive(:checkout_status).and_return(:unknown)

      expect(run).to eq("checkout_status_unclear" => [first.id, second.id])
    end
  end
end
