# frozen_string_literal: true

# A checkout voided while its provider draft could still be paid is queued for the draft's removal at the provider
# (cleanup_status 'pending', cleanup_queued_at), and the removal's outcome is recorded on the row: 'deleted', 'gone'
# (the provider no longer had it) or 'paid' (found paid, never deleted). cleanup_attempted_at is when the last attempt
# claimed the row. A cleanup belongs to a checkout with a draft that is void, or paid once its draft was found paid.
# Additive: no existing row changes (every row starts with no cleanup).
class AddDraftCleanupToPaymentCheckouts < ActiveRecord::Migration[8.1]
  STATUS_CHECK = "payment_checkouts_cleanup_status_check"
  SUBJECT_CHECK = "payment_checkouts_cleanup_subject_check"
  PENDING_INDEX = "index_payment_checkouts_cleanup_pending"

  # Raised by #down while cleanups are recorded: dropping the columns would lose them.
  class CleanupsRecorded < StandardError; end

  def up
    add_column :payment_checkouts, :cleanup_status, :string
    add_column :payment_checkouts, :cleanup_queued_at, :datetime
    add_column :payment_checkouts, :cleanup_attempted_at, :datetime
    add_check_constraint :payment_checkouts, "cleanup_status IS NULL OR cleanup_status IN ('pending', 'deleted', 'gone', 'paid')",
                         name: STATUS_CHECK
    add_check_constraint :payment_checkouts, <<~SQL.squish, name: SUBJECT_CHECK
      cleanup_status IS NULL OR (provider_id IS NOT NULL AND cleanup_queued_at IS NOT NULL
        AND (status = 'void' OR (status = 'paid' AND cleanup_status = 'paid')))
    SQL
    add_index :payment_checkouts, :id, where: "cleanup_status = 'pending'", name: PENDING_INDEX
  end

  # Refuses while any checkout holds a cleanup: dropping the columns would lose the queued removals and their outcomes.
  def down
    recorded = select_value("SELECT COUNT(*) FROM payment_checkouts WHERE cleanup_status IS NOT NULL OR cleanup_attempted_at IS NOT NULL").to_i
    raise CleanupsRecorded, "payment_checkouts holds #{recorded} draft cleanups; export them before rolling back, nothing was changed" if recorded.positive?

    remove_index :payment_checkouts, name: PENDING_INDEX
    remove_check_constraint :payment_checkouts, name: SUBJECT_CHECK
    remove_check_constraint :payment_checkouts, name: STATUS_CHECK
    remove_column :payment_checkouts, :cleanup_attempted_at
    remove_column :payment_checkouts, :cleanup_queued_at
    remove_column :payment_checkouts, :cleanup_status
  end
end
