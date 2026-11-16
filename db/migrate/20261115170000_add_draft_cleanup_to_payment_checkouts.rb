# frozen_string_literal: true

# A checkout voided while its provider draft could still be paid is queued for the draft's removal at the provider
# (cleanup_status 'pending'), and the removal's outcome is recorded on the row: 'deleted', 'gone' (the provider no
# longer had it) or 'paid' (found paid, never deleted). cleanup_attempted_at is when the last attempt claimed the row.
# Additive: no existing row changes (every row starts with no cleanup).
class AddDraftCleanupToPaymentCheckouts < ActiveRecord::Migration[8.1]
  STATUS_CHECK = "payment_checkouts_cleanup_status_check"
  VOID_CHECK = "payment_checkouts_cleanup_only_void_check"

  def up
    add_column :payment_checkouts, :cleanup_status, :string
    add_column :payment_checkouts, :cleanup_attempted_at, :datetime
    add_check_constraint :payment_checkouts, "cleanup_status IS NULL OR cleanup_status IN ('pending', 'deleted', 'gone', 'paid')",
                         name: STATUS_CHECK
    add_check_constraint :payment_checkouts, "cleanup_status IS NULL OR (status = 'void' AND provider_id IS NOT NULL)",
                         name: VOID_CHECK
    add_index :payment_checkouts, :id, where: "cleanup_status = 'pending'", name: "index_payment_checkouts_cleanup_pending"
  end

  # Refuses while any checkout holds a cleanup: dropping the columns would lose the queued removals and their outcomes.
  def down
    recorded = select_value("SELECT COUNT(*) FROM payment_checkouts WHERE cleanup_status IS NOT NULL OR cleanup_attempted_at IS NOT NULL").to_i
    if recorded.positive?
      raise "payment_checkouts holds #{recorded} draft cleanups; export them before rolling back, nothing was changed"
    end

    remove_index :payment_checkouts, name: "index_payment_checkouts_cleanup_pending"
    remove_check_constraint :payment_checkouts, name: VOID_CHECK
    remove_check_constraint :payment_checkouts, name: STATUS_CHECK
    remove_column :payment_checkouts, :cleanup_attempted_at
    remove_column :payment_checkouts, :cleanup_status
  end
end
