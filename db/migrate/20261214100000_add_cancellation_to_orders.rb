# frozen_string_literal: true

# A shop order is cancelled instead of deleted: the order, its items and its CC money rows stay, and the order records
# when it was cancelled and by which user. Both columns are nullable and start empty, so every existing order
# stays as it is.
#
# Lock waits are bounded (as in AddStatusToOrders): the orders table is small, so the foreign key is added and
# validated in the one transaction, and the timeout is what stops a busy table from queueing checkouts behind
# the migration.
#
# down drops the columns only while no order is cancelled. A cancelled order's refund rows stay in cc_moneys
# when the columns go, so the orders would look uncancelled and a second cancel would refund them again; down
# therefore stops, changing nothing, until the maintainers have settled the cancelled orders.
class AddCancellationToOrders < ActiveRecord::Migration[8.1]
  def up
    execute "SET LOCAL lock_timeout = '5s'"
    add_column :orders, :cancelled_at, :datetime
    add_reference :orders, :cancelled_by, type: :integer, null: true, index: true,
                                          foreign_key: { to_table: :users }
  end

  def down
    execute "SET LOCAL lock_timeout = '5s'"
    refuse_while_orders_are_cancelled
    remove_reference :orders, :cancelled_by, foreign_key: { to_table: :users }, index: true
    remove_column :orders, :cancelled_at
  end

  private

  def refuse_while_orders_are_cancelled
    count = select_value("SELECT count(*) FROM orders WHERE cancelled_at IS NOT NULL").to_i
    return if count.zero?

    raise ActiveRecord::IrreversibleMigration,
          "#{count} order(s) are cancelled and the columns that say so would be dropped while their refund rows stay " \
          "in cc_moneys, so nothing was changed. Settle them with the maintainers first."
  end
end
