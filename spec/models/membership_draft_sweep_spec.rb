# frozen_string_literal: true

require "rails_helper"

# Membership::DraftSweep: a membership draft is created on Shopify before its id is stored, so the open drafts that
# carry a membership marker are reconciled against the memberships. Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe Membership::DraftSweep, type: :model,
                                       mutant_expression: ["Membership::DraftSweep*", "Membership::OrphanDraft*"] do
  include ShopSpecHelpers
  include ActiveSupport::Testing::TimeHelpers

  let!(:shopify) { stub_shopify_admin! }
  let(:operating_tag) { Membership.draft_order_operating_tag }
  let(:old) { 2.hours.ago.iso8601 }
  let(:gid) { "gid://shopify/DraftOrder/1" }
  let(:tier) { create(:membership_tier, title_en: "1 Semester Membership", duration: 120) }

  around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

  def membership_with_draft!(stored: nil, status: "pending")
    create(:membership, user: create(:user, :regular_user), membership_tier: tier, status: status,
                        start_date: nil, end_date: nil, shopify_draft_order_id: stored)
  end

  def draft_node(id, membership, status: "OPEN", tags: nil, created_at: old)
    { "id" => id, "status" => status, "tags" => tags || [operating_tag, "membership:#{membership.id}"],
      "createdAt" => created_at }
  end

  def sweep(*nodes)
    shopify.draft_pages = [nodes]
    described_class.run
  end

  describe "tagging" do
    it "marks a draft created for a checkout with the operating tag and the membership's marker" do
      membership = membership_with_draft!
      membership.checkout_link

      create_call = shopify.calls.find { |c| c[:query].include?("draftOrderCreate") }
      tags = create_call[:variables].dig(:input, :tags)
      expect(tags).to eq([operating_tag, "membership:#{membership.id}"])
      expect(Membership.marked_for?(tags, membership.id)).to be(true)
      expect(Membership.marked_for?(tags, membership.id + 1)).to be(false)
    end
  end

  describe "listing" do
    it "asks Shopify for this environment's payable membership drafts only" do
      sweep
      listing = shopify.calls.find { |c| c[:query].include?("shopifyOpenDrafts") }
      expect(listing[:variables][:query]).to eq("(status:open OR status:invoice_sent) tag:#{operating_tag}")
    end
  end

  describe "drafts it closes" do
    it "deletes an old draft no membership stores and leaves the row as it is" do
      membership = membership_with_draft!
      report = sweep(draft_node(gid, membership))

      expect(shopify.deleted_ids).to eq([gid])
      expect(report.counts[:deleted]).to eq(1)
      expect(report).to be_ok
      expect(membership.reload).to be_pending
    end

    it "deletes the draft of an expired membership and keeps the id the row stored" do
      membership = membership_with_draft!(stored: gid, status: "expired")
      report = sweep(draft_node(gid, membership))

      expect(shopify.deleted_ids).to eq([gid])
      expect(membership.reload).to have_attributes(status: "expired", shopify_draft_order_id: gid)
      expect(report.counts[:deleted]).to eq(1)
    end

    it "deletes an old draft when the pending membership stores a different one, and keeps that one" do
      membership = membership_with_draft!(stored: "gid://shopify/DraftOrder/2")
      sweep(draft_node(gid, membership))

      expect(shopify.deleted_ids).to eq([gid])
      expect(membership.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/2")
    end

    it "deletes the draft of a membership whose row is gone" do
      membership = membership_with_draft!
      node = draft_node(gid, membership)
      Membership.where(id: membership.id).delete_all
      report = sweep(node)

      expect(shopify.deleted_ids).to eq([gid])
      expect(report.counts[:deleted]).to eq(1)
    end

    it "counts a draft Shopify no longer has as cleared, so a second run changes nothing" do
      membership = membership_with_draft!
      node = draft_node(gid, membership)
      sweep(node)
      shopify.missing_ids << gid
      report = sweep(node)

      expect(shopify.deleted_ids).to eq([gid])
      expect(report.counts).to include(deleted: 0, cleared: 1)
      expect(report).to be_ok
    end
  end

  describe "drafts it leaves alone" do
    it "keeps the draft a pending membership stores" do
      membership = membership_with_draft!(stored: gid)
      report = sweep(draft_node(gid, membership))

      expect(shopify.deleted_ids).to be_empty
      expect(report.counts[:kept]).to eq(1)
    end

    it "keeps a draft younger than the minimum age, which its creator may be about to store" do
      membership = membership_with_draft!
      report = sweep(draft_node(gid, membership, created_at: 10.minutes.ago.iso8601))

      expect(shopify.deleted_ids).to be_empty
      expect(report.counts).to include(kept: 0, deleted: 0)
    end

    it "keeps a draft whose creation time is unknown" do
      membership = membership_with_draft!
      report = sweep(draft_node(gid, membership, created_at: nil))

      expect(shopify.deleted_ids).to be_empty
      expect(report).to be_ok
    end

    it "does not delete a draft Shopify reports paid when it is fetched" do
      membership = membership_with_draft!
      shopify.draft_statuses[gid] = "COMPLETED"
      report = sweep(draft_node(gid, membership))

      expect(shopify.deleted_ids).to be_empty
      expect(report.counts[:kept]).to eq(1)
    end

    it "does not touch a draft without the marker, or another environment's or kind's draft, and counts the first" do
      membership = membership_with_draft!
      other_environment = ["makerepo_other_membership", "membership:#{membership.id}"]
      other_kind = [operating_tag, "job_order:#{membership.id}"]
      report = sweep(draft_node(gid, membership, tags: [operating_tag]),
                     draft_node("gid://shopify/DraftOrder/2", membership, tags: other_environment),
                     draft_node("gid://shopify/DraftOrder/3", membership, tags: other_kind))

      expect(shopify.deleted_ids).to be_empty
      expect(report.counts[:unmarked]).to eq(2)
    end

    it "refuses to delete a draft whose tags do not name the membership when it is fetched" do
      membership = membership_with_draft!
      listed = draft_node(gid, membership)
      renamed = [operating_tag, "membership:#{membership.id + 1}"]
      shopify.on_query = lambda do |query, _variables|
        listed["tags"] = renamed if query.include?("getDraftOrder")
      end
      allow(Rails.error).to receive(:report)
      report = sweep(listed)

      expect(shopify.deleted_ids).to be_empty
      expect(report).not_to be_ok
      expect(report.unresolved.first).to include("membership ##{membership.id} (draft_not_voidable)")
    end

    it "refuses a draft in a status it does not know" do
      membership = membership_with_draft!
      shopify.draft_statuses[gid] = "SOMETHING_NEW"
      allow(Rails.error).to receive(:report)
      report = sweep(draft_node(gid, membership))

      expect(shopify.deleted_ids).to be_empty
      expect(report.unresolved.first).to include("draft_not_voidable")
    end

    it "lists a draft Shopify will not delete as unresolved and keeps the id" do
      membership = membership_with_draft!(stored: gid, status: "expired")
      shopify.delete_user_errors = [{ "field" => "id", "message" => "Draft order is locked" }]
      allow(Rails.error).to receive(:report)
      report = sweep(draft_node(gid, membership))

      expect(report.unresolved_gids).to eq([gid])
      expect(membership.reload.shopify_draft_order_id).to eq(gid)
    end
  end

  describe "the kill switch" do
    it "deletes nothing when more drafts are orphans than the cap" do
      stub_const("Membership::DraftSweep::MAX_DELETES", 1)
      memberships = Array.new(3) { membership_with_draft! }
      allow(Rails.error).to receive(:report)
      report = sweep(*memberships.each_with_index.map { |m, i| draft_node("gid://shopify/DraftOrder/#{i + 1}", m) })

      expect(shopify.deleted_ids).to be_empty
      expect(report.unresolved.first).to include("NOTHING was deleted", "Membership::DraftSweep.run(max_deletes: 3)")
    end

    it "counts a backed draft as not an orphan" do
      stub_const("Membership::DraftSweep::MAX_DELETES", 1)
      backed = Array.new(3) { |i| membership_with_draft!(stored: "gid://shopify/DraftOrder/#{i + 1}") }
      report = sweep(*backed.each_with_index.map { |m, i| draft_node("gid://shopify/DraftOrder/#{i + 1}", m) })

      expect(report.counts[:kept]).to eq(3)
      expect(report).to be_ok
    end
  end

  it "runs beside the other sweeps: each takes its own lock" do
    expect(described_class::LOCK_KEY).not_to eq(JobOrder::DraftSweep::LOCK_KEY)
    expect(described_class::LOCK_KEY).not_to eq(LockerRental::DraftSweep::LOCK_KEY)
  end
end
