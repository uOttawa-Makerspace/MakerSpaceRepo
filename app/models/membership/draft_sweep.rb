# frozen_string_literal: true

# Reclaims the Shopify drafts no membership points at (the rules are in ShopifyDraftSweep).
#
# A membership draft is created on Shopify outside any lock and stored afterwards (Membership::Checkout), so a
# timeout, or a database error or crash between the two, leaves a payable draft no membership points at. Every
# membership draft carries a marker naming its membership (Payments::ShopifyAdapter::MARKERS: the environment's
# operating tag, "makerepo_membership", plus "membership:<id>"). Per draft, in ONE locked operation
# (Membership.reconcile_orphan_draft!): the membership is kept as it is, and the draft is fetched and deleted (never
# when Shopify reports it paid) unless the membership is pending and stores this draft. A draft younger than MIN_AGE is
# left alone: its creator may still be about to store it. Drafts made before memberships carried a marker have none
# and are never listed or touched.
class Membership
  class DraftSweep < ShopifyDraftSweep
    SUMMARY_MESSAGE = "membership draft sweep: unresolved drafts"
    LOCK_KEY = Zlib.crc32("Membership::DraftSweep")
    MIN_AGE = 1.hour

    private

    def model = Membership

    def record_label = "membership"

    def record_id_key = :membership_id

    def min_age = MIN_AGE

    def reconcile_draft(membership_id, gid, may_delete:, context:)
      Membership.reconcile_orphan_draft!(membership_id, gid, may_delete: may_delete)
    end

    # The drafts the database does not back, counted with one query over all the memberships.
    def orphan_count(drafts, _context)
      rows = Membership.where(id: drafts.map(&:last).uniq).pluck(:id, :status, :shopify_draft_order_id).to_h { |id, status, stored| [id, [status, stored]] }
      drafts.count { |gid, membership_id| !(rows[membership_id] && Membership.backs_draft?(gid, status: rows[membership_id][0], stored_gid: rows[membership_id][1])) }
    end
  end
end
