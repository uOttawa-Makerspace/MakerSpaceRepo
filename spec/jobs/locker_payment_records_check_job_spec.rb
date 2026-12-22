# frozen_string_literal: true

require "rails_helper"

RSpec.describe LockerPaymentRecordsCheckJob, type: :job do
  it "reports a locker payment without a ledger entry, and changes nothing" do
    rental = create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) }
    payment = rental.record_payment(shopify_order_id: "9100")
    payment.update_column(:ledger_entry_id, nil)
    reports = []
    allow(Rails.error).to receive(:report) { |error, **opts| reports << [error.class, opts[:context]] }

    expect { described_class.perform_now }.not_to(change { [payment.reload.attributes, PaymentLedgerEntry.count] })
    expect(reports).to eq([[LockerRental::PaymentRecordsCheck::Difference,
                            { check: "ledger_entry_missing", count: 1, ids: [payment.id] }]])
  end

  describe "run twice" do
    let(:adapter) { instance_double(Payments::ShopifyAdapter) }
    let(:gid) { "gid://shopify/DraftOrder/30" }

    before do
      create(:locker_rental, :active, shopify_draft_order_id: gid)
      allow(Payments::ShopifyAdapter).to receive(:new).and_return(adapter)
      allow(adapter).to receive(:checkout_status).with(gid).and_return(:paid)
      allow(Rails.error).to receive(:report)
    end

    # The first run records the checkout of the stored draft Shopify says is paid; the second finds it recorded
    # and does not ask Shopify again.
    it_behaves_like "a job that is safe to run twice" do
      let(:run_job) { -> { described_class.perform_now } }
      let(:stored_state) { -> { SafeToRunTwice.table(PaymentCheckout) } }
      let(:outside_writes) { -> { [] } }
    end
  end
end
