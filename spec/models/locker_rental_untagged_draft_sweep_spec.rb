# frozen_string_literal: true

require "rails_helper"

# LockerRental::UntaggedDraftSweep: the open locker drafts of this environment made before drafts carried a rental
# marker are listed (dry run) or closed (apply) unless a rental awaiting payment stores them. Shopify is stubbed
# (FakeShopifyAdmin).
# Also selected for ShopifyDraftSweep, whose report this kind extends with its own outcomes.
RSpec.describe LockerRental::UntaggedDraftSweep,
               type: :model, mutant_expression: ["LockerRental::UntaggedDraftSweep*", "ShopifyDraftSweep*",
                                                  "LockerRental.settle_orphan_draft"] do
  include ActiveSupport::Testing::TimeHelpers

  let!(:shopify) { stub_shopify_admin! }
  let(:tag) { LockerRental.draft_order_operating_tag }
  let(:reports) { [] }

  around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

  before { allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] } }

  def gid(number) = "gid://shopify/DraftOrder/#{number}"

  def node(id, tags: [tag], status: "OPEN", created: 2.days.ago)
    { "id" => id, "status" => status, "tags" => tags, "createdAt" => created&.iso8601 }
  end

  def listing(*nodes) = shopify.draft_pages = [nodes]

  def storing(draft, state: :await_payment)
    create(:locker_rental, :await_payment).tap { |r| r.update_columns(state: state, shopify_draft_order_id: draft) }
  end

  def dry_run(**options) = described_class.run(**options)

  def apply(**options) = described_class.run(apply: true, **options)

  describe "a dry run" do
    it "lists an old payable untagged draft no rental stores, and changes nothing" do
      listing(node(gid(1)))
      report, sweep = dry_run

      expect(sweep.listed).to eq([gid(1)])
      expect(sweep.closed).to be_empty
      expect(report.counts).to eq(kept: 0, deleted: 0, cleared: 0, unmarked: 0, listed: 1)
      expect(report).to be_ok
      expect(shopify.calls.map { |c| c[:query] }).to all(include("shopifyOpenDrafts"))
    end

    it "keeps a draft a rental awaiting payment stores, and lists one stored only by a rental in another state" do
      storing(gid(1))
      storing(gid(2), state: :active)
      storing(gid(2), state: :cancelled)
      listing(node(gid(1)), node(gid(2)))
      report, sweep = dry_run

      expect(sweep.listed).to eq([gid(2)])
      expect(report.counts).to include(kept: 1, listed: 1)
    end

    it "lists a draft stored by a rental awaiting payment only when it stores that very draft" do
      storing(gid(3))
      listing(node(gid(1)))

      expect(dry_run.last.listed).to eq([gid(1)])
    end

    it "has no cap: it lists every orphan whatever the cap" do
      stub_const("#{described_class}::MAX_DELETES", 0)
      listing(node(gid(1)), node(gid(2)))
      report, sweep = dry_run(max_deletes: 0)

      expect(sweep.listed).to eq([gid(1), gid(2)])
      expect(report).to be_ok
    end
  end

  describe "which drafts are listed" do
    it "takes OPEN and INVOICE_SENT drafts, never a paid or unknown one" do
      listing(node(gid(1)), node(gid(2), status: "INVOICE_SENT"),
              node(gid(3), status: "COMPLETED"), node(gid(4), status: "SOMETHING"))

      expect(dry_run.last.listed).to eq([gid(1), gid(2)])
    end

    it "takes only this environment's locker drafts that carry no rental marker" do
      listing(node(gid(1), tags: "#{tag}, other"),
              node(gid(2), tags: [tag, "locker_rental:7"]),
              node(gid(3), tags: [tag, "locker_rental:"]),
              node(gid(4), tags: ["makerepo_other_locker"]),
              node(gid(5), tags: [JobOrder.draft_order_operating_tag]),
              node(gid(6), tags: [tag, "job_order:7"]))

      expect(dry_run.last.listed).to eq([gid(1), gid(6)])
    end

    it "takes a draft from exactly a day old, not a second younger, and never one without a creation time" do
      listing(node(gid(1), created: 24.hours.ago), node(gid(2), created: 24.hours.ago + 1.second),
              node(gid(3), created: nil))

      expect(dry_run.last.listed).to eq([gid(1)])
    end

    it "skips a node without an id" do
      listing(node(nil), node(""), node(gid(1)))
      report, sweep = dry_run

      expect(sweep.listed).to eq([gid(1)])
      expect(report.counts[:unmarked]).to eq(0)
    end
  end

  describe "an apply run" do
    it "closes the orphan, keeps the stored draft and leaves every rental row as it was" do
      kept = storing(gid(2))
      other = storing(gid(1), state: :active)
      listing(node(gid(1)), node(gid(2)))
      report, sweep = apply

      expect(shopify.deleted_ids).to eq([gid(1)])
      expect(sweep.closed).to eq([gid(1)])
      expect(sweep.listed).to be_empty
      expect(report.counts).to eq(kept: 1, deleted: 1, cleared: 0, unmarked: 0, listed: 0)
      expect([kept.reload.shopify_draft_order_id, other.reload.shopify_draft_order_id]).to eq([gid(2), gid(1)])
    end

    it "counts a draft Shopify no longer has as cleared, and closed" do
      shopify.missing_ids << gid(1)
      listing(node(gid(1)))
      report, sweep = apply

      expect(report.counts).to include(cleared: 1, deleted: 0)
      expect(sweep.closed).to eq([gid(1)])
      expect(shopify.deleted_ids).to be_empty
    end

    it "keeps, and does not close, a draft Shopify reports paid when it is fetched" do
      shopify.draft_statuses[gid(1)] = "COMPLETED"
      listing(node(gid(1)))
      report, sweep = apply

      expect(report.counts).to include(kept: 1, deleted: 0)
      expect(sweep.closed).to be_empty
      expect(shopify.deleted_ids).to be_empty
    end

    it "changes nothing more when it runs again after Shopify removed the draft" do
      listing(node(gid(1)))
      apply
      listing
      report, sweep = apply

      expect(shopify.deleted_ids).to eq([gid(1)])
      expect(sweep.closed).to be_empty
      expect(report.counts.values).to all(eq(0))
    end

    it "leaves a draft whose tags gained a marker since the listing, as unresolved" do
      listing(node(gid(1)))
      shopify.on_query = lambda do |query, _variables|
        shopify.draft_pages.first.first["tags"] = [tag, "locker_rental:1"] if query.include?("getDraftOrder")
      end
      report, sweep = apply

      expect(shopify.deleted_ids).to be_empty
      expect(sweep.closed).to be_empty
      expect(report.unresolved).to eq(["#{gid(1)} of locker draft ##{gid(1)} (draft_not_voidable): " \
                                       "the draft order is not an unmarked draft of this environment"])
      expect(report.unresolved_gids).to eq([gid(1)])
    end

    it "leaves a draft whose rental row is busy, as unresolved, and goes on with the next" do
      listing(node(gid(1)), node(gid(2)))
      shopify.on_query = lambda do |query, variables|
        raise ActiveRecord::LockWaitTimeout, "busy row" if query.include?("getDraftOrder") && variables[:id] == gid(1)
      end
      report, sweep = apply

      expect(report.unresolved).to eq(["#{gid(1)} of locker draft ##{gid(1)} (busy): busy row"])
      expect(sweep.closed).to eq([gid(2)])
    end

    it "closes each draft in its own transaction, never inside a caller's, and names itself when refused" do
      listing(node(gid(1)))
      report, sweep = ApplicationRecord.transaction { apply }

      expect(shopify.calls.map { |c| c[:query] }).to all(include("shopifyOpenDrafts"))
      expect(sweep.closed).to be_empty
      expect(report.unresolved).to eq(["#{gid(1)} of locker draft ##{gid(1)} (unexpected): " \
                                       "LockerRental::UntaggedDraftSweep must run as its own transaction"])
    end

    it "reports a deadlock on its own, with the draft's id, and the run's summary" do
      listing(node(gid(1)))
      shopify.on_query = lambda do |query, _variables|
        raise ActiveRecord::Deadlocked, "deadlock" if query.include?("getDraftOrder")
      end
      report, = apply

      expect(report.unresolved).to eq(["#{gid(1)} of locker draft ##{gid(1)} (deadlock): deadlock"])
      deadlock = reports.find { |error, _| error.is_a?(ActiveRecord::Deadlocked) }
      expect(deadlock.last[:context])
        .to eq(draft_order_id: gid(1), occurrences: 1, where: "#{described_class}#reconcile")
      expect(reports.map { |error, _| error.message }).to include(described_class::SUMMARY_MESSAGE)
    end
  end

  describe "the kill switch" do
    it "deletes nothing when the orphans exceed the cap, counting only the drafts no rental awaiting payment stores" do
      storing(gid(3))
      listing(node(gid(1)), node(gid(2)), node(gid(3)))
      report, sweep = apply(max_deletes: 1)

      expect(shopify.deleted_ids).to be_empty
      expect(sweep.closed).to be_empty
      expect(report.unresolved.first)
        .to start_with("2 orphan draft(s) found, more than the cap of 1: NOTHING was deleted")
    end

    it "goes ahead when the orphans are within the cap, though more drafts are listed" do
      storing(gid(3))
      listing(node(gid(1)), node(gid(2)), node(gid(3)))
      report, sweep = apply(max_deletes: 2)

      expect(sweep.closed).to eq([gid(1), gid(2)])
      expect(report.counts).to include(kept: 1, deleted: 2)
      expect(report).to be_ok
    end

    it "uses MAX_DELETES as the cap of an apply run by default" do
      stub_const("#{described_class}::MAX_DELETES", 1)
      listing(node(gid(1)), node(gid(2)))
      report, = apply

      expect(shopify.deleted_ids).to be_empty
      expect(report.unresolved.first).to start_with("2 orphan draft(s) found, more than the cap of 1")
    end

    it "does not close a draft that lost its rental during the run once the run has closed the cap" do
      rental = storing(gid(2))
      listing(node(gid(1)), node(gid(2)))
      shopify.on_query = lambda do |query, _variables|
        rental.update_column(:state, "active") if query.include?("draftOrderDelete")
      end
      report, sweep = apply(max_deletes: 1)

      expect(shopify.deleted_ids).to eq([gid(1)])
      expect(sweep.closed).to eq([gid(1)])
      expect(report.unresolved).to eq(["1 orphan draft(s) found during the run beyond the cap of 1: NOT deleted. " \
                                       "Check that this is the right database, then rerun with an explicit cap " \
                                       "(LockerRental::UntaggedDraftSweep.run(max_deletes: 2))"])
      expect(report.unresolved_gids).to eq([gid(2)])
    end
  end

  it "reports an unresolved run once, with its own stable message" do
    listing(node(gid(1)))
    shopify.delete_user_errors = [{ "field" => "id", "message" => "locked" }]
    apply

    summaries = reports.select { |error, _| error.is_a?(ShopifyDraftSweep::Unresolved) }
    expect(summaries.map { |error, _| error.message }).to eq(["locker untagged draft sweep: unresolved drafts"])
    expect(summaries.first.last[:context])
      .to include(unresolved_draft_order_ids: [gid(1)], where: "#{described_class}#run")
  end

  it "takes its own sweep lock, apart from the marked-draft sweep's" do
    expect(described_class::LOCK_KEY).not_to eq(LockerRental::DraftSweep::LOCK_KEY)
  end
end
