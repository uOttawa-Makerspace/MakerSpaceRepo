# frozen_string_literal: true

require "rails_helper"

# LockerRental one method at a time, for outcomes the wider locker specs leave open.
RSpec.describe LockerRental, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:moment) { Time.utc(2026, 10, 20, 12, 0, 0) }
  let(:staff) { create(:user, :staff) }

  def reports
    @reports ||= [].tap do |list|
      allow(Rails.error).to receive(:report) { |error, **options| list << [error, options] }
    end
  end

  describe "who may be given a locker", mutant_expression: "LockerRental#renter_eligible?" do
    def built(**attributes) = LockerRental.new(rented_by: build(:user, **attributes))

    it "judges a renter not saved yet by its attributes" do
      expect(built.renter_eligible?).to be(true)
      expect(built(deleted: true).renter_eligible?).to be(false)
      expect(built(deactivated_at: moment).renter_eligible?).to be(false)
    end

    it "reads a saved renter's row" do
      rental = create(:locker_rental)
      expect(rental.renter_eligible?).to be(true)
      expect(rental.renter_eligible?(lock: false)).to be(true)

      create(:user) # another eligible renter says nothing about this one
      rental.rented_by.deactivate!
      expect(rental.renter_eligible?).to be(false)
    end

    it "is false without a renter" do
      expect(LockerRental.new.renter_eligible?).to be(false)
    end
  end

  describe "one pending request for each user", mutant_expression: "LockerRental#only_one_request_per_user" do
    let(:renter) { create(:user) }

    %i[reviewing await_payment].each do |state|
      it "refuses a second request while one is #{state}" do
        first = state == :reviewing ? [] : [state]
        create(:locker_rental, *first, rented_by: renter)
        second = build(:locker_rental, rented_by: renter)

        expect(second).not_to be_valid
        expect(second.errors.where(:rented_by, :request_under_review)).to be_present
      end
    end

    it "is not blocked by another user's request, or by the renter's own closed rental" do
      create(:locker_rental)
      create(:locker_rental, :active, rented_by: renter)

      expect(build(:locker_rental, rented_by: renter)).to be_valid
    end

    it "lets staff assign an active locker beside a pending request" do
      create(:locker_rental, rented_by: renter)

      expect(create(:locker_rental, :active, rented_by: renter)).to be_persisted
    end
  end

  describe "a new term",
           mutant_expression: ["LockerRental#started_new_term?"] do
    def moved(rental, **changes)
      rental.update!(decided_by: staff, **changes)
      rental.started_new_term?
    end

    it "starts when an active or cancelled rental goes back to payment" do
      expect(moved(create(:locker_rental, :active), state: :await_payment)).to be(true)
      cancelled = create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) }
      expect(moved(cancelled, state: :await_payment)).to be(true)
    end

    it "does not start otherwise" do
      expect(moved(create(:locker_rental, :active), staff_notes: "note")).to be(false)
      expect(moved(create(:locker_rental, :active), state: :cancelled)).to be(false)
      reviewing = create(:locker_rental, locker: create(:locker), owned_until: 30.days.from_now)
      expect(moved(reviewing, state: :await_payment)).to be(false)
    end
  end

  describe "the date a rental was cancelled", mutant_expression: "LockerRental#set_cancellation_date" do
    let(:rental) { create(:locker_rental, :active).tap { |r| travel_to(moment) { r.update!(state: :cancelled) } } }

    it "is when it was cancelled, and later saves keep it" do
      rental.update!(staff_notes: "note")

      expect(rental.reload.cancelled_at).to eq(moment)
    end

    it "moves to the new date when a reopened rental is cancelled again" do
      rental.update!(state: :await_payment, decided_by: staff)

      travel_to(moment + 1.day) { rental.update!(state: :cancelled) }

      expect(rental.reload.cancelled_at).to eq(moment + 1.day)
    end

    it "is filled in for a cancelled rental that has none" do
      rental.update_column(:cancelled_at, nil)

      travel_to(moment + 1.day) { rental.update!(staff_notes: "note") }

      expect(rental.reload.cancelled_at).to eq(moment + 1.day)
    end
  end

  describe "the notice flags when the end date is set",
           mutant_expression: ["LockerRental#owned_until_moved_later?", "LockerRental#assign_owned_until"] do
    def told(**attributes)
      create(:locker_rental, :active, **attributes).tap do |rental|
        rental.update_columns(notified_of_cancellation_at: moment, contacted_for_clearance: true)
      end
    end

    def flags(rental) = [rental.notified_of_cancellation_at, rental.contacted_for_clearance]

    def assigned(rental, date)
      rental.assign_owned_until(date)
      flags(rental)
    end

    it "are cleared by a later date, or an open end" do
      expect(assigned(told, 90.days.from_now)).to eq([nil, false])
      expect(assigned(told, nil)).to eq([nil, false])
    end

    it "are cleared when an open-ended rental gets a date" do
      expect(assigned(told(owned_until: nil, indefinite: "1"), 30.days.from_now)).to eq([nil, false])
    end

    it "stay for an earlier or unchanged date" do
      rental = told

      expect(assigned(rental, rental.owned_until - 1.day)).to eq([moment, true])
      expect(assigned(told(owned_until: nil, indefinite: "1"), nil)).to eq([moment, true])
    end

    it "leave a flag staff set by hand when no notice was recorded" do
      rental = create(:locker_rental, :active)
      rental.update_columns(contacted_for_clearance: true)

      expect(assigned(rental, 90.days.from_now)).to eq([nil, true])
    end

    it "stay on a rental not saved yet" do
      rental = build(:locker_rental, :active, notified_of_cancellation_at: moment, contacted_for_clearance: true)

      expect(assigned(rental, 90.days.from_now)).to eq([moment, true])
    end
  end

  describe "forgetting a stored draft", mutant_expression: "LockerRental#forget_draft_order_id" do
    let(:rental) { create(:locker_rental, :await_payment).tap { |r| r.update_column(:shopify_draft_order_id, "d-1") } }

    it "clears that draft on this rental only" do
      other = create(:locker_rental, :await_payment).tap { |r| r.update_column(:shopify_draft_order_id, "d-1") }

      rental.forget_draft_order_id("d-1")

      expect(rental.shopify_draft_order_id).to be_nil
      expect([rental.reload.shopify_draft_order_id, other.reload.shopify_draft_order_id]).to eq([nil, "d-1"])
    end

    it "leaves a newer draft stored" do
      rental.forget_draft_order_id("d-0")

      expect(rental.shopify_draft_order_id).to eq("d-1")
      expect(rental.reload.shopify_draft_order_id).to eq("d-1")
    end
  end

  describe "a malformed amount on a paid order", mutant_expression: "LockerRental#report_malformed_amounts" do
    let(:rental) { create(:locker_rental, :await_payment) }

    def pay(**options) = rental.record_payment(shopify_order_id: "m-1", **options)

    it "is reported once for each figure, naming the order and the rental" do
      reports

      pay(malformed_amounts: ["order total", "locker amount"])

      expect(reports.map { |error, _| [error.class, error.message] }).to eq(
        ["order total", "locker amount"].map do |what|
          [LockerPayment::MalformedPaymentAmount,
           "paid locker order m-1: #{what} is malformed or out of range; stored as nil (rental #{rental.id})"]
        end
      )
      expect(reports.map(&:last).uniq).to eq(
        [{ handled: true, severity: :error, context: { locker_rental_id: rental.id, shopify_order_id: "m-1" } }]
      )
    end

    it "is not reported when every figure could be read" do
      reports

      pay(malformed_amounts: nil)

      expect(reports).to eq([])
    end

    it "waits for the surrounding transaction to commit" do
      reports
      during = nil

      LockerRental.transaction do
        pay(malformed_amounts: ["order total"])
        during = reports.size
      end

      expect([during, reports.size]).to eq([0, 1])
    end
  end

  describe "the pay link",
           mutant_expression: ["LockerRental#checkout_link", "LockerRental#open_checkout_link",
                               "LockerRental#create_checkout_draft", "LockerRental#serve_open_checkout",
                               "LockerRental#link_unless_gone"] do
    let(:url) { "https://shop.example.test/invoices/abc" }
    let(:rental) { create(:locker_rental, :await_payment) }
    let!(:fake) { stub_shopify_admin! }

    def meanwhile(on, &block)
      fake.on_query = lambda do |query, _|
        next unless query.include?(on)

        fake.on_query = nil
        block.call
      end
    end

    def held_payment
      LockerPayment.create!(locker_rental: rental, shopify_order_id: "h-1", status: "held",
                            hold_reason: "rental_cancelled", paid_at: moment)
    end

    # Another request gives this claim its draft while Shopify makes ours, then `change` happens.
    def drafted_by_another_request
      meanwhile("draftOrderCreate") do
        PaymentCheckout.where(reference: rental).update_all(provider_id: "gid://shopify/DraftOrder/theirs")
        yield
      end
    end

    def link_and_state = [rental.checkout_link, rental.checkout_state]

    it "is served for a new draft" do
      expect(link_and_state).to eq([url, :link])
    end

    let(:stored_gid) { "gid://shopify/DraftOrder/stored" }

    def stored_draft
      rental.update_column(:shopify_draft_order_id, stored_gid)
      PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: stored_gid, status: "open")
    end

    it "is unavailable, with nothing asked of Shopify, for a rental not awaiting payment" do
      stored_draft
      rental.update_columns(state: "cancelled")

      expect(link_and_state).to eq([nil, :unavailable])
      expect(fake.calls).to eq([])
    end

    it "is refused to a deactivated renter" do
      rental.rented_by.deactivate!

      expect(link_and_state).to eq([nil, :ineligible])
      expect(fake.calls).to eq([])
    end

    it "is unavailable and reported when something fails" do
      fake.on_query = ->(*) { raise Faraday::ConnectionFailed, "down" }
      reports

      expect(link_and_state).to eq([nil, :unavailable])
      expect(reports.map(&:last).last).to include(context: { locker_rental_id: rental.id, step: "checkout_link" })
    end

    it "says a held payment is being processed, and asks Shopify for nothing" do
      stored_draft
      held_payment

      expect(link_and_state).to eq([nil, :processing])
      expect(fake.calls).to eq([])
    end

    it "is served from the stored draft, making no other" do
      stored_draft

      expect(link_and_state).to eq([url, :link])
      expect(fake.created_ids).to eq([])
    end

    it "replaces a stored draft Shopify no longer has" do
      stored_draft
      fake.missing_ids << stored_gid

      expect(link_and_state).to eq([url, :link])
      expect(rental.reload.shopify_draft_order_id).to eq(fake.draft_id)
    end

    it "is unavailable, not a link, when Shopify's address is not safe to link to" do
      fake.invoice_url = "http://shop.example.test/invoices/abc"

      expect(link_and_state).to eq([nil, :unavailable])
    end

    it "takes the draft an earlier attempt made for its claim" do
      claim = PaymentCheckout.create!(reference: rental, provider: "shopify")
      fake.draft_pages = [[{ "id" => stored_gid, "status" => "OPEN",
                             "tags" => [Payments::ShopifyAdapter.checkout_tag(claim.id)] }]]

      expect(link_and_state).to eq([url, :link])
      expect(fake.created_ids).to eq([])
    end

    it "makes no draft for a claim another request drafted meanwhile" do
      theirs = "gid://shopify/DraftOrder/theirs"
      stored_draft
      fake.missing_ids << stored_gid
      meanwhile("getDraftOrder") do
        PaymentCheckout.where(reference: rental).update_all(status: "void")
        PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: theirs, status: "open")
      end

      rental.checkout_link

      expect(fake.created_ids).to eq([])
    end

    it "is not served when the rental was cancelled while its draft was made" do
      drafted_by_another_request { LockerRental.where(id: rental.id).update_all(state: "cancelled") }

      expect(link_and_state).to eq([nil, :unavailable])
    end

    it "is not served when the renter was deactivated while its draft was made" do
      drafted_by_another_request { rental.rented_by.deactivate! }

      expect(link_and_state).to eq([nil, :unavailable])
    end

    it "says processing when a payment was held while its draft was made" do
      meanwhile("draftOrderCreate") { held_payment }

      expect(link_and_state).to eq([nil, :processing])
    end

    it "is unavailable, without looking for a draft, when the claim was voided while it was drafted" do
      meanwhile("draftOrderCreate") { PaymentCheckout.where(reference: rental).update_all(status: "void") }
      reports

      expect(link_and_state).to eq([nil, :unavailable])
      expect(fake.calls.count { |call| call[:query].include?("getDraftOrder") }).to eq(0)
      expect(reports).to eq([])
    end

    it "is none when Shopify no longer has the draft just made" do
      fake.missing_ids << fake.draft_id

      expect(rental.checkout_link).to be_nil
    end

    it "claims nothing when the rental is cancelled while a gone draft is looked up" do
      rental.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/gone")
      fake.missing_ids << "gid://shopify/DraftOrder/gone"
      meanwhile("getDraftOrder") { LockerRental.where(id: rental.id).update_all(state: "cancelled") }
      reports

      expect(rental.checkout_link).to be_nil
      expect(reports).to eq([])
      expect(fake.created_ids).to eq([])
    end
  end

  describe "a draft with a status nobody expects", mutant_expression: "LockerRental#report_unknown_draft_status" do
    let!(:fake) { stub_shopify_admin!.tap { |f| f.draft_status = "ARCHIVED" } }

    before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

    def viewed(gid)
      rental = create(:locker_rental, :await_payment)
      rental.update_column(:shopify_draft_order_id, gid)
      rental.checkout_link
      rental
    end

    it "is reported with the draft and its status, once a day for each draft" do
      reports
      travel_to(moment)
      first = viewed("d-1")
      first.checkout_link
      viewed("d-2")

      expect(reports.map { |error, _| error.message })
        .to eq(['draft order d-1 has status "ARCHIVED"', 'draft order d-2 has status "ARCHIVED"'])
      expect(reports.first.last[:context]).to eq(locker_rental_id: first.id, step: "serve_draft")

      travel_to(moment + 23.hours)
      first.checkout_link
      expect(reports.size).to eq(2)

      travel_to(moment + 25.hours)
      first.checkout_link
      expect(reports.size).to eq(3)
    end
  end

  describe "the locker line of a paid order",
           mutant_expression: ["LockerRental#locker_line_amount", "LockerRental#locker_line_matcher"] do
    let(:rental) { create(:locker_rental, :await_payment) }
    let(:title) { "TEST locker on #{Rails.env} environment." }

    it "is nil for a rental without a locker" do
      expect(create(:locker_rental).locker_line_amount([{ "title" => title, "price" => "4.00" }])).to be_nil
    end

    it "is matched by title, and a line without one is another line" do
      expect(rental.locker_line_amount([{ "price" => "3.00" }, { "title" => title, "price" => "4.00" }]))
        .to eq(BigDecimal("4.00"))
    end

    it "is matched by the size's variant in production, and a line without one is another line" do
      rental.locker.locker_size.update!(shopify_gid: "gid://shopify/ProductVariant/77")
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("production"))

      lines = [{ "title" => title, "price" => "3.00" }, { "variant_id" => 77, "price" => "4.00" }]

      expect(rental.locker_line_amount(lines)).to eq(BigDecimal("4.00"))
    end

  end
end
