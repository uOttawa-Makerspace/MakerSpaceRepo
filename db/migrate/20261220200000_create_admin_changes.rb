# frozen_string_literal: true

# The history of what admins (and staff, for booking access) changed on a member's account: one row per change,
# written in the same transaction as the change itself. `subject` is the member changed, `actor` who changed it
# (NULL for a change made by the system, e.g. from the console). `details` holds ids and the changed values only
# (a role before and after, the space ids added and removed), never names or other personal data. Records start
# at deploy; nothing is backfilled. Kept indefinitely (doc/maintenance.md).
#
# Users are only ever soft-deleted, so both foreign keys keep the default (refuse) and the history of a deleted
# account stays. down refuses while the table holds any row: dropping it would lose the history.
#
# Rehearsed with migrehearse.sh on a scratch copy of a recent backup: up creates the empty table and changes no
# other table's row count; down drops it; up again recreates it.
class CreateAdminChanges < ActiveRecord::Migration[8.1]
  ACTIONS = %w[
    role_changed spaces_changed
    account_deactivated account_reactivated account_locked account_unlocked account_deleted account_restored
    booking_access_approved booking_access_declined booking_access_revoked
    membership_granted membership_revoked
    certification_demoted certification_restored
  ].freeze

  def up
    create_table :admin_changes do |t|
      t.references :subject, null: false, index: false, foreign_key: { to_table: :users }
      t.references :actor, index: false, foreign_key: { to_table: :users }
      t.string :action, null: false
      t.jsonb :details, null: false, default: {}
      t.datetime :occurred_at, null: false

      t.index %i[subject_id occurred_at]
      t.index %i[actor_id occurred_at]
      t.index :occurred_at
      t.check_constraint "action IN (#{ACTIONS.map { |a| "'#{a}'" }.join(', ')})", name: "admin_changes_action_check"
      t.check_constraint "jsonb_typeof(details) = 'object'", name: "admin_changes_details_object_check"
    end
  end

  def down
    rows = select_value("SELECT COUNT(*) FROM admin_changes").to_i
    if rows.positive?
      raise ActiveRecord::IrreversibleMigration,
            "admin_changes holds #{rows} row(s) of change history; export them before rolling back, nothing was changed"
    end

    drop_table :admin_changes
  end
end
