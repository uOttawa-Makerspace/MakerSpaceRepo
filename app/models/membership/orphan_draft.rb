# frozen_string_literal: true

class Membership
  # What Membership::DraftSweep asks of a membership: whether the database backs a Shopify draft, and the one locked
  # operation that settles a draft no membership backs.
  module OrphanDraft
    extend ActiveSupport::Concern

    # The fetched draft is not this environment's draft of the membership, or is in a state the sweep does not delete.
    class Refused < StandardError; end

    class_methods do
      # Whether the stored draft `gid` is the invoice the database backs: the membership is pending (an open checkout)
      # and its stored shopify_draft_order_id is this draft. An expired, failed, revoked or paid membership has no
      # checkout left to pay (expiry deletes the draft it closes), and a draft a pending membership does not store is
      # one nobody can still be asked to pay.
      def backs_draft?(gid, status:, stored_gid:) = status.to_s == 'pending' && stored_gid == gid

      # Membership::DraftSweep's decision about the listed draft `gid` marked for membership `membership_id`, made AND
      # carried out under ONE row lock (a paying member, or an expiry run, changes the row meanwhile): the row is
      # re-read, and only a draft it does not back is deleted (never one Shopify reports paid). No membership row is
      # deleted or changed: a stored draft id stays on the row, as expiry leaves it. A row that is gone has no lock to
      # take: its draft is settled the same way. Returns a ShopifyDraftSweep::Outcome: done(:kept | :deleted |
      # :cleared), or refused (:delete_cap when `may_delete` is false and the draft is not backed,
      # :draft_not_voidable, :busy, :deadlock).
      def reconcile_orphan_draft!(membership_id, gid, may_delete:)
        own_transaction('Membership.reconcile_orphan_draft!') do
          membership = lock.find_by(id: membership_id)
          next ShopifyDraftSweep::Outcome.done(:kept) if membership&.backs_draft?(gid)
          next ShopifyDraftSweep::Outcome.refused(:delete_cap) unless may_delete

          ShopifyDraftSweep::Outcome.done(settle_orphan_draft(gid, membership_id))
        end
      rescue ActiveRecord::LockWaitTimeout => e
        ShopifyDraftSweep::Outcome.refused(:busy, e)
      rescue ActiveRecord::Deadlocked => e
        ShopifyDraftSweep::Outcome.refused(:deadlock, e)
      rescue Refused => e
        ShopifyDraftSweep::Outcome.refused(:draft_not_voidable, e)
      end

      # :kept (paid: it became an order), :cleared (Shopify no longer has it) or :deleted. The draft is fetched first
      # and must carry this environment's tag and exactly this membership's marker; a paid draft is never sent a
      # delete. Refuses (Refused) anything else.
      def settle_orphan_draft(gid, membership_id)
        state, draft = Payments::ShopifyAdapter::DraftOrders.fetch_or_raise(gid)
        return :cleared if state == :gone
        refuse_unless_marked!(draft, membership_id)
        return :kept if Payments::ShopifyAdapter::DraftStatus.paid?(draft)

        refuse_unknown_status!(draft)
        delete_orphan_draft(gid, "Membership #{membership_id}")
      end

      private

      def refuse_unless_marked!(draft, membership_id)
        return if marked_for?(draft['tags'], membership_id)

        raise Refused, "the draft order is not marked for membership ##{membership_id} of this environment"
      end

      def refuse_unknown_status!(draft)
        return if Payments::ShopifyAdapter::DraftStatus.payable?(draft)

        raise Refused, "the draft order has the unknown status #{draft['status'].inspect}"
      end

      def delete_orphan_draft(gid, record)
        result = Payments::ShopifyAdapter::DraftRemoval.call(gid, record: record)
        outcome = { deleted: :deleted, gone: :cleared, completed: :kept }[result.outcome]
        return outcome if outcome

        raise Refused, "Shopify did not delete the draft order: #{result.refusal}"
      end
    end

    def backs_draft?(gid) = self.class.backs_draft?(gid, status: status, stored_gid: shopify_draft_order_id)
  end
end
