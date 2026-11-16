# frozen_string_literal: true

require "rails_helper"

RSpec.describe LockerVoidedDraftCleanupJob, type: :job do
  let!(:fake) { stub_shopify_admin! }
  let(:lines) { [] }

  before { allow(Rails.logger).to receive(:info) { |line| lines << line } }

  it "removes a queued draft, records it on the checkout, and logs the counts" do
    gid = "gid://shopify/DraftOrder/51"
    fake.missing_ids << gid
    checkout = PaymentCheckout.create!(reference: create(:locker_rental), provider: "shopify", provider_id: gid,
                                       status: :void, cleanup_status: :pending)

    described_class.perform_now
    expect(checkout.reload.cleanup_status).to eq("gone")
    expect(lines).to include("[LockerVoidedDraftCleanupJob] gone: 1")
  end

  it "logs that nothing was queued, and asks Shopify nothing" do
    described_class.perform_now
    expect(lines).to include("[LockerVoidedDraftCleanupJob] nothing queued")
    expect(fake.calls).to be_empty
  end
end
