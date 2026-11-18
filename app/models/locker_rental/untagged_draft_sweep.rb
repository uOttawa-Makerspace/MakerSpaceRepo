# frozen_string_literal: true

# One-off clean-up of the locker drafts made before locker drafts carried a rental marker: open drafts with this
# environment's locker tag, no locker_rental marker, and that no rental awaiting payment stores. Run by
# `rake lockers:untagged_drafts`, which only lists them; `rake lockers:untagged_drafts[apply]` closes them after the
# list has been approved.
#
# It is the ShopifyDraftSweep (listing, kill switch, fail-closed reporting, advisory lock) with a different rule for
# what is listed and what is kept: a draft a rental awaiting payment stores is kept, as it is that rental's invoice
# (LockerRental.backs_draft?), checked again inside the transaction that deletes, which locks every rental storing the
# draft; a draft stored by a rental in any other state is closed like one no rental stores (nobody may be asked to pay
# it any more), and the rental keeps its stored id; a draft younger than MIN_AGE is left alone (during a rollout the
# previous code may still be creating unmarked drafts whose rental has not stored them yet); a paid draft is never
# touched (it is not listed, and is checked again when fetched); a draft with a marker is left to
# LockerRental::DraftSweep.
# No rental row is changed. A draft Shopify no longer has counts as cleared, so a second run changes nothing.
class LockerRental
  class UntaggedDraftSweep < ShopifyDraftSweep
    SUMMARY_MESSAGE = "locker untagged draft sweep: unresolved drafts"
    LOCK_KEY = Zlib.crc32("LockerRental::UntaggedDraftSweep")
    OUTCOMES = %i[kept deleted cleared unmarked listed].freeze
    MIN_AGE = 24.hours

    # The gids a dry run listed (what an apply run would close), and the gids an apply run closed (the audit trail).
    attr_reader :listed, :closed

    # A dry run (the default) lists and changes nothing, and has no cap: it is only a list.
    def self.run(apply: false, max_deletes: MAX_DELETES)
      sweep = new(apply: apply, max_deletes: apply ? max_deletes : Float::INFINITY)
      [sweep.run, sweep]
    end

    def initialize(apply: false, max_deletes: MAX_DELETES)
      super(max_deletes: max_deletes)
      @apply = apply
      @listed = []
      @closed = []
    end

    private

    def model = LockerRental

    def record_label = "locker draft"

    def record_id_key = :draft_order_id

    def min_age = MIN_AGE

    # [gid, gid] for a payable draft of this environment with no locker marker at all (the record id is the gid).
    def marked(node)
      return nil unless Payments::ShopifyAdapter::DraftStatus::PAYABLE.include?(node["status"]) && unmarked_here?(node["tags"])
      return nil unless old_enough?(node)

      [node["id"], node["id"]] if node["id"].present?
    end

    # This environment's locker draft with no locker marker at all.
    def unmarked_here?(tags)
      model.draft_order_processable?(tags) && model.draft_tag_list(tags).none? { |t| t.start_with?("#{model.draft_marker_name}:") }
    end

    def orphan_count(drafts, _context)
      stored = LockerRental.where(shopify_draft_order_id: drafts.map(&:first)).pluck(:shopify_draft_order_id, :state)
      drafts.count { |gid, _| !backed_by?(stored, gid) }
    end

    def reconcile_draft(gid, _gid, may_delete:, context:)
      return dry_run_listing(gid) unless @apply

      ApplicationRecord.own_transaction("LockerRental::UntaggedDraftSweep") { close_unless_stored(gid, may_delete) }
    rescue ActiveRecord::LockWaitTimeout => e
      Outcome.refused(:busy, e)
    rescue ActiveRecord::Deadlocked => e
      Outcome.refused(:deadlock, e)
    rescue LockerRental::OrphanDraftRefused => e
      Outcome.refused(:draft_not_voidable, e)
    end

    # Decided and deleted in one transaction: every rental that stores the draft is locked (so none moves back to
    # awaiting payment meanwhile), and one awaiting payment keeps it; the check is made again right before the delete.
    def close_unless_stored(gid, may_delete)
      return Outcome.done(:kept) if backed?(LockerRental.lock, gid)
      return Outcome.refused(:delete_cap) unless may_delete

      outcome = LockerRental.settle_orphan_draft(gid, "the draft order is not an unmarked draft of this environment") { |tags| unmarked_here?(tags) }
      @closed << gid if %i[deleted cleared].include?(outcome)
      Outcome.done(outcome)
    end

    def dry_run_listing(gid)
      return Outcome.done(:kept) if backed?(LockerRental, gid)

      @listed << gid
      Outcome.done(:listed)
    end

    # Whether a rental storing the draft `gid` backs it (LockerRental.backs_draft?: it awaits payment); `rentals` is
    # LockerRental, or LockerRental.lock to lock every rental that stores it.
    def backed?(rentals, gid) = backed_by?(rentals.where(shopify_draft_order_id: gid).pluck(:shopify_draft_order_id, :state), gid)

    # Whether any [stored draft id, state] row backs the draft `gid`.
    def backed_by?(rows, gid)
      rows.any? { |stored_gid, state| LockerRental.backs_draft?(gid, state: state, stored_gid: stored_gid) }
    end
  end
end
