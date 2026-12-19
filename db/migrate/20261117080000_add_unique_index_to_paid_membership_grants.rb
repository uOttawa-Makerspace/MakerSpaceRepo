# frozen_string_literal: true

require Rails.root.join("lib/unique_index_guard")

# A member holds at most one paid granted membership (no Shopify draft order: the faculty grant, a custom grant, an
# order matched by email) per tier and end date. The faculty grant looks its membership up by exactly that key, so
# two checks at once cannot both add one. Every other way a grant is made stacks it after the member's latest
# active membership, so its end date is always new. Memberships bought through a Shopify draft order are left out.
# If a key already has more than one row, the migration stops, changing nothing, and lists the ids; it never
# changes or removes rows. `down` only drops the index.
class AddUniqueIndexToPaidMembershipGrants < ActiveRecord::Migration[8.1]
  include UniqueIndexGuard
  disable_ddl_transaction!

  INDEX_NAME = "index_memberships_on_paid_grant_user_tier_and_end"
  WHERE = "status = 'paid' AND shopify_draft_order_id IS NULL"

  def up
    add_unique_index_concurrently :memberships, %i[user_id membership_tier_id end_date], name: INDEX_NAME, where: WHERE
  end

  def down
    remove_unique_index_concurrently :memberships, name: INDEX_NAME
  end
end
