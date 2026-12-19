# frozen_string_literal: true

require Rails.root.join("lib/unique_index_guard")

# A member holds at most one pending membership (an open checkout) per tier. If a member and tier still have more
# than one, the migration stops, changing nothing, and names the task that closes the older rows after review; it
# never changes or removes rows. `down` only drops the index.
class AddUniqueIndexToPendingMemberships < ActiveRecord::Migration[8.1]
  include UniqueIndexGuard
  disable_ddl_transaction!

  INDEX_NAME = "index_memberships_on_pending_user_and_tier"
  REMEDY = "List them with `bin/rails memberships:pending_duplicates`; once the maintainers have reviewed the list, " \
           "close the extra rows with `bin/rails \"memberships:pending_duplicates[apply]\"` " \
           "(doc/maintenance.md, \"Pending membership duplicates\"), then run the migration again"

  def up
    add_unique_index_concurrently :memberships, %i[user_id membership_tier_id],
                                  name: INDEX_NAME, where: "status = 'pending'", remedy: REMEDY
  end

  def down
    remove_unique_index_concurrently :memberships, name: INDEX_NAME
  end
end
