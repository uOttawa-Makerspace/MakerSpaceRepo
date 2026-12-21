# frozen_string_literal: true

require "rails_helper"

# LockerRental::DraftSweep: a locker draft is created on Shopify before its id is stored, so the open drafts that
# carry a locker marker are reconciled against the rentals. Shopify is stubbed (FakeShopifyAdmin).
# Also selected for ShopifyDraftSweep, which these examples reach through the locker kind.
RSpec.describe LockerRental::DraftSweep, type: :model,
                                          mutant_expression: ["LockerRental::DraftSweep*", "ShopifyDraftSweep*",
                                                               "LockerRental.reconcile_orphan_draft!",
                                                               "LockerRental.settle_orphan_draft",
                                                               "LockerRental.delete_orphan_draft"] do
  include ShopSpecHelpers
  include ActiveSupport::Testing::TimeHelpers

  let!(:shopify) { stub_shopify_admin! }
  let(:operating_tag) { LockerRental.draft_order_operating_tag }
  let(:old) { 2.hours.ago.iso8601 }
  let(:gid) { "gid://shopify/DraftOrder/1" }

  around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

  def rental_with_draft!(stored: nil, state: :await_payment)
    create(:locker_rental, :await_payment).tap do |r|
      r.update_columns(state: state.to_s, shopify_draft_order_id: stored)
    end
  end

  def draft_node(id, rental, status: "OPEN", tags: nil, created_at: old)
    { "id" => id, "status" => status, "tags" => tags || [operating_tag, "locker_rental:#{rental.id}"], "createdAt" => created_at }
  end

  def sweep(*nodes, pages: nil)
    shopify.draft_pages = pages || [nodes]
    described_class.run
  end

  describe "tagging" do
    it "marks a draft created for a checkout with the operating tag, the rental's marker and the checkout's tag" do
      rental = create(:locker_rental, :await_payment)
      rental.checkout_link

      create_call = shopify.calls.find { |c| c[:query].include?("draftOrderCreate") }
      checkout_tag = Payments::ShopifyAdapter.checkout_tag(PaymentCheckout.find_by!(reference: rental).id)
      expect(create_call[:variables].dig(:input, :tags)).to eq([operating_tag, "locker_rental:#{rental.id}", checkout_tag])
      expect(LockerRental.marked_for?(create_call[:variables].dig(:input, :tags), rental.id)).to be(true)
      expect(LockerRental.marked_for?([operating_tag, "locker_rental:#{rental.id + 1}"], rental.id)).to be(false)
    end
  end

  describe "listing" do
    it "asks Shopify for this environment's payable locker drafts only" do
      sweep
      listing = shopify.calls.find { |c| c[:query].include?("shopifyOpenDrafts") }
      expect(listing[:variables][:query]).to eq("(status:open OR status:invoice_sent) tag:#{operating_tag}")
    end
  end

  describe "drafts it closes" do
    it "deletes an old draft no rental stores, and leaves the rental row as it is" do
      rental = rental_with_draft!
      report = sweep(draft_node(gid, rental))

      expect(shopify.deleted_ids).to eq([gid])
      expect(report.counts[:deleted]).to eq(1)
      expect(report).to be_ok
      expect(rental.reload).to be_await_payment
    end

    it "deletes the old draft of a cancelled rental and forgets the id the rental stored for it" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      report = sweep(draft_node(gid, rental))

      expect(shopify.deleted_ids).to eq([gid])
      expect(rental.reload.shopify_draft_order_id).to be_nil
      expect(rental).to be_cancelled
      expect(report.counts[:deleted]).to eq(1)
    end

    it "deletes an old draft when the rental waiting for payment stores a different one, and keeps that one" do
      rental = rental_with_draft!(stored: "gid://shopify/DraftOrder/2")
      sweep(draft_node(gid, rental))

      expect(shopify.deleted_ids).to eq([gid])
      expect(rental.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/2")
    end

    it "deletes the draft of a rental whose row is gone" do
      rental = rental_with_draft!
      node = draft_node(gid, rental)
      LockerRental.where(id: rental.id).delete_all
      report = sweep(node)

      expect(shopify.deleted_ids).to eq([gid])
      expect(report.counts[:deleted]).to eq(1)
    end

    it "counts a draft Shopify no longer has as cleared, so a second run changes nothing" do
      rental = rental_with_draft!
      node = draft_node(gid, rental)
      sweep(node)
      shopify.missing_ids << gid
      report = sweep(node)

      expect(shopify.deleted_ids).to eq([gid])
      expect(report.counts).to include(deleted: 0, cleared: 1)
      expect(report).to be_ok
    end
  end

  describe "drafts it leaves alone" do
    it "keeps the draft a rental waiting for payment stores" do
      rental = rental_with_draft!(stored: gid)
      report = sweep(draft_node(gid, rental))

      expect(shopify.deleted_ids).to be_empty
      expect(report.counts[:kept]).to eq(1)
      expect(rental.reload.shopify_draft_order_id).to eq(gid)
    end

    it "keeps a draft younger than the minimum age, which its creator may be about to store" do
      rental = rental_with_draft!
      report = sweep(draft_node(gid, rental, created_at: 10.minutes.ago.iso8601))

      expect(shopify.deleted_ids).to be_empty
      expect(report.counts).to include(kept: 0, deleted: 0)
    end

    it "keeps a draft whose creation time is unknown" do
      rental = rental_with_draft!
      report = sweep(draft_node(gid, rental, created_at: nil))

      expect(shopify.deleted_ids).to be_empty
      expect(report).to be_ok
    end

    it "does not touch a paid draft, listed or found paid when it is fetched" do
      rental = rental_with_draft!
      sweep(draft_node(gid, rental, status: "COMPLETED"))
      shopify.draft_statuses[gid] = "COMPLETED"
      report = sweep(draft_node(gid, rental))

      expect(shopify.deleted_ids).to be_empty
      expect(report.counts[:kept]).to eq(1)
    end

    it "does not touch a draft without a locker marker, or another environment's draft, and counts the first" do
      rental = rental_with_draft!
      report = sweep(draft_node(gid, rental, tags: [operating_tag]),
                     draft_node("gid://shopify/DraftOrder/2", rental, tags: ["makerepo_other_locker", "locker_rental:#{rental.id}"]),
                     draft_node("gid://shopify/DraftOrder/3", rental, tags: [operating_tag, "job_order:#{rental.id}"]))

      expect(shopify.deleted_ids).to be_empty
      expect(report.counts[:unmarked]).to eq(2)
    end

    it "refuses to delete a draft whose tags do not name the rental when it is fetched" do
      rental = rental_with_draft!
      listed = draft_node(gid, rental)
      shopify.on_query = ->(q, _v) { listed["tags"] = [operating_tag, "locker_rental:#{rental.id + 1}"] if q.include?("getDraftOrder") }
      allow(Rails.error).to receive(:report)
      report = sweep(listed)

      expect(shopify.deleted_ids).to be_empty
      expect(report).not_to be_ok
      expect(report.unresolved.first).to include("locker rental ##{rental.id} (draft_not_voidable)")
    end

    it "lists a draft Shopify will not delete as unresolved and keeps the id" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      shopify.delete_user_errors = [{ "field" => "id", "message" => "Draft order is locked" }]
      allow(Rails.error).to receive(:report)
      report = sweep(draft_node(gid, rental))

      expect(report.unresolved_gids).to eq([gid])
      expect(rental.reload.shopify_draft_order_id).to eq(gid)
    end
  end

  describe "the kill switch" do
    it "deletes nothing when more drafts are orphans than the cap" do
      stub_const("LockerRental::DraftSweep::MAX_DELETES", 1)
      rentals = Array.new(3) { rental_with_draft! }
      allow(Rails.error).to receive(:report)
      report = sweep(*rentals.each_with_index.map { |r, i| draft_node("gid://shopify/DraftOrder/#{i + 1}", r) })

      expect(shopify.deleted_ids).to be_empty
      expect(report.unresolved.first).to include("NOTHING was deleted", "LockerRental::DraftSweep.run(max_deletes: 3)")
    end
  end

  # The decision for one listed draft, made under the rental's row lock (called as the sweep calls it).
  describe "LockerRental.reconcile_orphan_draft!" do
    let(:logged) { [] }

    before { allow(Rails.logger).to receive(:warn) { |line = nil, &block| logged << (line || block&.call).to_s } }

    def reconcile(rental_id, may_delete: true)
      LockerRental.reconcile_orphan_draft!(rental_id, gid, may_delete: may_delete)
    end

    def open_checkout_of(rental)
      PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: gid, status: :open)
    end

    it "keeps the draft a rental waiting for payment stores, without asking Shopify" do
      rental = rental_with_draft!(stored: gid)
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: nil, error: nil, value: :kept)
      expect(shopify.calls).to be_empty
    end

    it "refuses with the delete cap, and asks Shopify nothing, when deleting is not allowed" do
      rental = rental_with_draft!(stored: "gid://shopify/DraftOrder/2")
      outcome = reconcile(rental.id, may_delete: false)

      expect(outcome).to have_attributes(reason: :delete_cap, error: nil, value: nil)
      expect(shopify.calls).to be_empty
    end

    it "deletes the draft, forgets the id the rental stored for it and voids its checkout" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      checkout = open_checkout_of(rental)
      shopify.draft_pages = [[draft_node(gid, rental)]]
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: nil, error: nil, value: :deleted)
      expect(shopify.deleted_ids).to eq([gid])
      expect(rental.reload.shopify_draft_order_id).to be_nil
      expect(checkout.reload.status).to eq("void")
    end

    it "clears a draft Shopify no longer has the same way" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      checkout = open_checkout_of(rental)
      shopify.missing_ids << gid
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: nil, value: :cleared)
      expect(shopify.deleted_ids).to be_empty
      expect(rental.reload.shopify_draft_order_id).to be_nil
      expect(checkout.reload.status).to eq("void")
    end

    it "keeps a draft found paid: no delete, the stored id and the open checkout stay" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      checkout = open_checkout_of(rental)
      shopify.draft_pages = [[draft_node(gid, rental)]]
      shopify.draft_statuses[gid] = "COMPLETED"
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: nil, value: :kept)
      expect(shopify.deleted_ids).to be_empty
      expect(rental.reload.shopify_draft_order_id).to eq(gid)
      expect(checkout.reload.status).to eq("open")
    end

    it "settles the draft of a rental whose row is gone, and has nothing else to change" do
      rental = rental_with_draft!
      shopify.draft_pages = [[draft_node(gid, rental)]]
      LockerRental.where(id: rental.id).delete_all
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: nil, value: :deleted)
      expect(shopify.deleted_ids).to eq([gid])
    end

    it "refuses a draft whose tags do not name the rental, with the reason, and changes nothing" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      shopify.draft_pages = [[draft_node(gid, rental, tags: [operating_tag, "locker_rental:#{rental.id + 1}"])]]
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: :draft_not_voidable, value: nil)
      expect(outcome.error).to be_a(LockerRental::OrphanDraftRefused)
      expect(outcome.error.message)
        .to eq("the draft order is not marked for locker rental ##{rental.id} of this environment")
      expect(shopify.deleted_ids).to be_empty
      expect(rental.reload.shopify_draft_order_id).to eq(gid)
    end

    it "refuses a draft answer that carries no tags at all" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      answer = [:found, { "id" => gid, "status" => "OPEN" }]
      allow(Payments::ShopifyAdapter::DraftOrders).to receive(:fetch_or_raise).with(gid).and_return(answer)
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: :draft_not_voidable, value: nil)
      expect(outcome.error).to be_a(LockerRental::OrphanDraftRefused)
      expect(shopify.deleted_ids).to be_empty
    end

    it "clears a draft that Shopify refuses to delete because it was removed meanwhile, the same way" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      checkout = open_checkout_of(rental)
      shopify.draft_pages = [[draft_node(gid, rental)]]
      shopify.lose_delete_race = :gone
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: nil, value: :cleared)
      expect(rental.reload.shopify_draft_order_id).to be_nil
      expect(checkout.reload.status).to eq("void")
    end

    it "keeps a draft that Shopify refuses to delete because it was paid meanwhile" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      shopify.draft_pages = [[draft_node(gid, rental)]]
      shopify.lose_delete_race = :paid
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: nil, value: :kept)
      expect(rental.reload.shopify_draft_order_id).to eq(gid)
    end

    it "refuses a draft answer that carries no status at all, saying so" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      tags = [operating_tag, "locker_rental:#{rental.id}"]
      answer = [:found, { "id" => gid, "tags" => tags }]
      allow(Payments::ShopifyAdapter::DraftOrders).to receive(:fetch_or_raise).with(gid).and_return(answer)
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: :draft_not_voidable)
      expect(outcome.error.message).to eq("the draft order has the unknown status nil")
    end

    it "refuses to run inside a caller's transaction, naming itself" do
      rental = rental_with_draft!

      expect { ApplicationRecord.transaction { reconcile(rental.id) } }
        .to raise_error(ArgumentError, "LockerRental.reconcile_orphan_draft! must run as its own transaction")
    end

    it "refuses a draft in a status that is neither payable nor paid" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      shopify.draft_pages = [[draft_node(gid, rental)]]
      shopify.draft_statuses[gid] = "SOMETHING_NEW"
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: :draft_not_voidable)
      expect(outcome.error.message).to eq('the draft order has the unknown status "SOMETHING_NEW"')
      expect(shopify.deleted_ids).to be_empty
    end

    it "refuses, naming Shopify's refusal, a draft Shopify will not delete, keeps the id and logs the rental" do
      rental = rental_with_draft!(stored: gid, state: :cancelled)
      shopify.draft_pages = [[draft_node(gid, rental)]]
      shopify.delete_user_errors = [{ "field" => "id", "message" => "Draft order is locked" }]
      outcome = reconcile(rental.id)

      expect(outcome).to have_attributes(reason: :draft_not_voidable, value: nil)
      expect(outcome.error.message).to eq("Shopify did not delete the draft order: #{Payments::ShopifyAdapter::DraftOrders.describe_user_errors(shopify.delete_user_errors)}")
      expect(rental.reload.shopify_draft_order_id).to eq(gid)
      expect(logged).to include("Shopify refused draft order delete (LockerRental #{rental.id}, draft #{gid}): " \
                                "Draft order is locked")
    end

    it "refuses as busy when the rental's row stays locked, and as a deadlock when the database picks a victim" do
      rental = rental_with_draft!
      {
        busy: ActiveRecord::LockWaitTimeout.new("waited"),
        deadlock: ActiveRecord::Deadlocked.new("victim")
      }.each do |reason, error|
        allow(LockerRental).to receive(:lock).and_raise(error)
        outcome = reconcile(rental.id)

        expect(outcome).to have_attributes(reason: reason, error: error, value: nil)
      end
    end
  end

  it "runs beside a job-order sweep: each takes its own lock" do
    expect(described_class::LOCK_KEY).not_to eq(JobOrder::DraftSweep::LOCK_KEY)
  end
end
