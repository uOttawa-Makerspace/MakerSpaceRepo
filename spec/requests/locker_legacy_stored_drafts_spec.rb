# frozen_string_literal: true

require "rails_helper"
require "rake"

# A draft stored by a rental before drafts carried a rental marker (only the environment's locker tag) and before
# checkout records were written, found still payable at Shopify while the rental does not await payment.
# Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe "Legacy stored locker drafts of rentals not awaiting payment", type: :request do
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

  describe "an active rental with no payment time" do
    let!(:rental) { stored(create(:locker_rental, :active)) }

    it "is recorded open by the records check, never queued, and kept by the untagged sweep" do
      LockerPaymentRecordsCheckJob.perform_now
      expect(checkout(rental)).to have_attributes(status: "open", cleanup_status: nil)

      travel 2.days
      LockerVoidedDraftCleanupJob.perform_now
      expect(checkout(rental).reload).to have_attributes(status: "open", cleanup_status: nil)
      expect(untagged_sweep.listed).to be_empty
      expect(fake.deleted_ids).to be_empty
    end
  end
end
