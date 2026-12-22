# frozen_string_literal: true

require "rails_helper"

RSpec.describe LockerVoidedDraftCleanupJob, type: :job do
  include ActiveSupport::Testing::TimeHelpers

  let!(:fake) { stub_shopify_admin! }
  let(:lines) { [] }

  before { allow(Rails.logger).to receive(:info) { |line| lines << line } }

  it "removes a queued draft, records it on the checkout, and logs the counts" do
    gid = "gid://shopify/DraftOrder/51"
    fake.missing_ids << gid
    checkout = PaymentCheckout.create!(reference: create(:locker_rental), provider: "shopify", provider_id: gid,
                                       status: :void, cleanup_status: :pending, cleanup_queued_at: Time.current)

    described_class.perform_now
    expect(checkout.reload.cleanup_status).to eq("gone")
    expect(lines).to include("[LockerVoidedDraftCleanupJob] gone: 1")
  end

  it "completes, and settles the rest of the batch, when one row raises" do
    failing, settled = %w[52 53].map do |n|
      PaymentCheckout.create!(reference: create(:locker_rental), provider: "shopify", provider_id: "gid://shopify/DraftOrder/#{n}",
                              status: :void, cleanup_status: :pending, cleanup_queued_at: Time.current)
    end
    fake.missing_ids << settled.provider_id
    fake.on_query = ->(_, variables) { raise Errno::ECONNRESET if variables[:id] == failing.provider_id }
    allow(Rails.error).to receive(:report)

    expect { described_class.perform_now }.not_to raise_error
    expect([failing, settled].map { |c| c.reload.cleanup_status }).to eq(%w[pending gone])
    expect(lines).to include("[LockerVoidedDraftCleanupJob] gone: 1, unresolved: 1")
  end

  it "logs that nothing was queued, and asks Shopify nothing" do
    described_class.perform_now
    expect(lines).to include("[LockerVoidedDraftCleanupJob] nothing queued")
    expect(fake.calls).to be_empty
  end

  describe "run twice" do
    around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

    it_behaves_like "a job that is safe to run twice" do
      before do
        gid = "gid://shopify/DraftOrder/61"
        rental = create(:locker_rental, :await_payment, shopify_draft_order_id: gid)
        fake.draft_id = gid
        fake.draft_pages = [[{ "id" => gid, "status" => "OPEN",
                               "tags" => [LockerRental.draft_order_operating_tag, "locker_rental:#{rental.id}"] }]]
        fake.draft_statuses[gid] = "OPEN"
        PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: gid, status: :void,
                                cleanup_status: :pending, cleanup_queued_at: 3.hours.ago)
      end

      let(:run_job) { -> { described_class.perform_now } }
      let(:stored_state) { -> { SafeToRunTwice.table(PaymentCheckout, LockerRental) } }
      let(:outside_writes) { -> { fake.calls.select { |call| call[:query].include?("draftOrderDelete") } } }
    end
  end
end
