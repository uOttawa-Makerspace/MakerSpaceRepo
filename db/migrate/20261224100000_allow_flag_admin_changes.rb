# frozen_string_literal: true

# Lets the change history record a flag added to or removed from an account: swaps the check constraint on
# admin_changes.action for one that also allows flag_added and flag_removed. No row is read into a new shape or
# changed. down refuses while such a row exists, since the old constraint would not hold, and otherwise restores
# the old constraint.
#
# Rehearsed with migrehearse.sh on scratch copies of two recent backups: up changes no table's row count and its
# schema matches db/schema.rb; down restores the constraint and up runs again with identical counts.
class AllowFlagAdminChanges < ActiveRecord::Migration[8.1]
  EARLIER_ACTIONS = %w[
    role_changed spaces_changed
    account_deactivated account_reactivated account_locked account_unlocked account_deleted account_restored
    booking_access_approved booking_access_declined booking_access_revoked
    membership_granted membership_revoked
    certification_demoted certification_restored
    volunteer_hours_corrected
  ].freeze

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    allow_actions(EARLIER_ACTIONS + %w[flag_added flag_removed])
  end

  def down
    execute "SET LOCAL lock_timeout = '5s'"
    execute "LOCK TABLE admin_changes IN ACCESS EXCLUSIVE MODE"
    rows = select_value("SELECT COUNT(*) FROM admin_changes WHERE action IN ('flag_added', 'flag_removed')").to_i
    if rows.positive?
      raise ActiveRecord::IrreversibleMigration,
            "admin_changes holds #{rows} row(s) of flag changes; export them before rolling back, " \
            "nothing was changed"
    end

    allow_actions(EARLIER_ACTIONS)
  end

  private

  def allow_actions(actions)
    remove_check_constraint :admin_changes, name: "admin_changes_action_check"
    add_check_constraint :admin_changes, "action IN (#{actions.map { |a| "'#{a}'" }.join(', ')})",
                         name: "admin_changes_action_check"
  end
end
