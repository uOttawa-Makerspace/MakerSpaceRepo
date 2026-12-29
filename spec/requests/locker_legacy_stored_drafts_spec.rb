# frozen_string_literal: true

require "rails_helper"
require "rake"

# A draft stored by a rental before drafts carried a rental marker (only the environment's locker tag) and before
# checkout records were written, found still payable at Shopify while the rental does not await payment.
# Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe "Legacy stored locker drafts of rentals not awaiting payment", type: :request,
  mutant_expression: [
    "LockerPaymentRecordsCheckJob*",
    "LockerVoidedDraftCleanupJob*",
    "LockerRental::UntaggedDraftSweep*",
  ] do
  include ActiveSupport::Testing::TimeHelpers

  let(:tag) { LockerRental.draft_order_operating_tag }
  let(:old_id) { "gid://shopify/DraftOrder/51" }
  let!(:fake) { stub_shopify_admin! }

  around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

  before do
    allow(Rails.error).to receive(:report)
    fake.draft_pages = [[{ "id" => old_id, "status" => "OPEN", "tags" => [tag], "createdAt" => 30.days.ago.iso8601 }]]
  end

  def stored(rental) = rental.tap { |r| r.update_column(:shopify_draft_order_id, old_id) }

  def checkout(rental) = PaymentCheckout.find_by(reference: rental, provider_id: old_id)

  def untagged_sweep(apply: false) = LockerRental::UntaggedDraftSweep.run(apply: apply).last

  { "an active rental with no payment time" => :active, "a cancelled rental" => :cancelled }.each do |label, state|
    describe label,
      mutant_expression: ["LockerRental::CheckoutRecords#void_unrecorded_payable_draft",
                          "LockerPaymentRecordsCheckJob*", "LockerVoidedDraftCleanupJob*",
                          "LockerRental::UntaggedDraftSweep*"] do
      let!(:rental) do
        rental = create(:locker_rental, :active)
        rental.update!(state: :cancelled) if state == :cancelled
        stored(rental)
      end

      it "is recorded void by the records check, keeps its stored id, and the voided-draft cleanup removes the draft" do
        LockerPaymentRecordsCheckJob.perform_now
        expect(checkout(rental)).to have_attributes(status: "void", cleanup_status: "pending", cleanup_queued_at: Time.current,
                                                    term: rental.owned_until&.to_date)
        expect(rental.reload.shopify_draft_order_id).to eq(old_id)
        expect(fake.deleted_ids).to be_empty # nothing is removed inside the check's transaction

        LockerVoidedDraftCleanupJob.perform_now
        expect(fake.deleted_ids).to eq([old_id])
        expect(checkout(rental).reload).to have_attributes(status: "void", cleanup_status: "deleted")
      end
    end
  end

  describe "an active rental with no payment time",
    mutant_expression: ["LockerRental::CheckoutRecords#void_unrecorded_payable_draft",
                        "LockerPaymentRecordsCheckJob*", "LockerVoidedDraftCleanupJob*",
                        "LockerRental::UntaggedDraftSweep*"] do
    let!(:rental) { stored(create(:locker_rental, :active)) }

    it "is recorded and queued once when the records check and the cleanup run twice" do
      2.times { LockerPaymentRecordsCheckJob.perform_now }
      expect(PaymentCheckout.where(reference: rental).pluck(:provider_id, :status, :cleanup_status)).to eq([[old_id, "void", "pending"]])
      expect(fake.calls.count { |c| c[:query].include?("getDraftOrder") }).to eq(1) # recorded: not asked again

      LockerVoidedDraftCleanupJob.perform_now
      travel 1.hour # past the cleanup lease
      LockerVoidedDraftCleanupJob.perform_now
      LockerPaymentRecordsCheckJob.perform_now
      expect(fake.deleted_ids).to eq([old_id])
      expect(PaymentCheckout.where(reference: rental).pluck(:status, :cleanup_status)).to eq([%w[void deleted]])
    end

    it "is listed and closed by the untagged sweep even before the records check, and the rental keeps its stored id" do
      expect(untagged_sweep.listed).to eq([old_id])
      expect(untagged_sweep(apply: true).closed).to eq([old_id])
      expect(fake.deleted_ids).to eq([old_id])
      expect(rental.reload.shopify_draft_order_id).to eq(old_id)
    end
  end

  describe "a rental awaiting payment" do
    let!(:rental) { stored(create(:locker_rental, :await_payment)) }

    it "is not asked of Shopify or queued by the records check, and the untagged sweep keeps its draft" do
      LockerPaymentRecordsCheckJob.perform_now
      expect(checkout(rental)).to be_nil
      expect(untagged_sweep.listed).to be_empty
      expect(untagged_sweep(apply: true).closed).to be_empty
      LockerVoidedDraftCleanupJob.perform_now
      expect(fake.calls.count { |c| c[:query].include?("getDraftOrder") }).to eq(0)
      expect(fake.deleted_ids).to be_empty
      expect(rental.reload.shopify_draft_order_id).to eq(old_id)
    end
  end
end
