# frozen_string_literal: true

require "rails_helper"

RSpec.describe JobOrderDraftSweepJob, type: :job do

  include ShopSpecHelpers
  include JobOrderSpecHelpers

  before { seed_job_statuses! }

  let!(:shopify) { stub_shopify_admin! }

  it "runs JobOrder::DraftSweep and is quiet when nothing is unresolved" do
    expect { described_class.perform_now }.not_to raise_error
  end

  it "completes while a draft is unresolved and reports once per kind of sweep (it must not fail every hour for the same draft)" do
    shopify.status = 502
    summaries = []
    allow(Rails.error).to receive(:report) { |error, **_| summaries << error.message }

    expect { described_class.perform_now }.not_to raise_error
    expect(summaries).to contain_exactly(JobOrder::DraftSweep::SUMMARY_MESSAGE, LockerRental::DraftSweep::SUMMARY_MESSAGE,
                                    Membership::DraftSweep::SUMMARY_MESSAGE)
  end

  it "still runs the locker sweep when the job-order sweep raises" do
    rental = create(:locker_rental, :await_payment)
    gid = "gid://shopify/DraftOrder/1"
    shopify.draft_pages = [[{ "id" => gid, "status" => "OPEN", "createdAt" => 2.hours.ago.iso8601,
                              "tags" => [LockerRental.draft_order_operating_tag, "locker_rental:#{rental.id}"] }]]
    allow(JobStatus).to receive(:completed).and_raise(JobStatus::Missing)
    allow(Rails.error).to receive(:report)

    expect { described_class.perform_now }.not_to raise_error
    expect(shopify.deleted_ids).to eq([gid])
  end

  it "also closes the old unreferenced locker drafts" do
    rental = create(:locker_rental, :await_payment)
    gid = "gid://shopify/DraftOrder/1"
    shopify.draft_pages = [[{ "id" => gid, "status" => "OPEN", "createdAt" => 2.hours.ago.iso8601,
                              "tags" => [LockerRental.draft_order_operating_tag, "locker_rental:#{rental.id}"] }]]

    described_class.perform_now

    expect(shopify.deleted_ids).to eq([gid])
  end

  it "also closes the old unreferenced membership drafts" do
    membership = create(:membership, status: "pending", start_date: nil, end_date: nil)
    gid = "gid://shopify/DraftOrder/1"
    shopify.draft_pages = [[{ "id" => gid, "status" => "OPEN", "createdAt" => 2.hours.ago.iso8601,
                              "tags" => [Membership.draft_order_operating_tag, "membership:#{membership.id}"] }]]

    described_class.perform_now

    expect(shopify.deleted_ids).to eq([gid])
    expect(membership.reload).to be_pending
  end

  it "keeps the draft a pending membership stores" do
    gid = "gid://shopify/DraftOrder/1"
    membership = create(:membership, status: "pending", start_date: nil, end_date: nil, shopify_draft_order_id: gid)
    shopify.draft_pages = [[{ "id" => gid, "status" => "OPEN", "createdAt" => 2.hours.ago.iso8601,
                              "tags" => [Membership.draft_order_operating_tag, "membership:#{membership.id}"] }]]

    described_class.perform_now

    expect(shopify.deleted_ids).to be_empty
  end

  it "still runs the membership sweep when the job-order sweep is unresolved or skipped, and when the locker one is" do
    membership = create(:membership, status: "pending", start_date: nil, end_date: nil)
    gid = "gid://shopify/DraftOrder/1"
    shopify.draft_pages = [[{ "id" => gid, "status" => "OPEN", "createdAt" => 2.hours.ago.iso8601,
                              "tags" => [Membership.draft_order_operating_tag, "membership:#{membership.id}"] }]]
    allow(JobStatus).to receive(:completed).and_raise(JobStatus::Missing)
    skipped = ShopifyDraftSweep::Report.new(counts: {}, unresolved: [], unresolved_gids: [], skipped: true)
    allow(LockerRental::DraftSweep).to receive(:run).and_return(skipped)
    allow(Rails.error).to receive(:report)

    expect { described_class.perform_now }.not_to raise_error
    expect(shopify.deleted_ids).to eq([gid])
  end

  it "is scheduled in config/recurring.yml for production and staging" do
    config = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)

    %w[production staging].each do |env|
      expect(config.dig(env, "job_order_draft_sweep", "class")).to eq("JobOrderDraftSweepJob")
    end
  end

  describe "run twice" do
    it_behaves_like "a job that is safe to run twice" do
      before do
        rental = create(:locker_rental, :await_payment)
        gid = "gid://shopify/DraftOrder/1"
        shopify.draft_pages = [[{ "id" => gid, "status" => "OPEN", "createdAt" => 2.hours.ago.iso8601,
                                  "tags" => [LockerRental.draft_order_operating_tag, "locker_rental:#{rental.id}"] }]]
        # Shopify no longer lists a draft it has deleted (the fake's listing is static).
        shopify.on_query = lambda do |query, variables|
          next unless query.include?("draftOrderDelete")

          gone = variables.dig(:input, :id)
          shopify.draft_pages = shopify.draft_pages.map { |page| page.reject { |node| node["id"] == gone } }
        end
      end

      let(:run_job) { -> { described_class.perform_now } }
      let(:stored_state) do
        -> { [SafeToRunTwice.table(JobOrder, LockerRental, Membership, PaymentCheckout), shopify.deleted_ids] }
      end
      let(:outside_writes) { -> { shopify.calls.select { |call| call[:query].include?("draftOrderDelete") } } }
    end
  end
end
