# frozen_string_literal: true

# Shop orders keep their status in a string column, `orders.status` ('in_progress' or 'completed', NOT NULL,
# default 'in_progress', held by the check `orders_status_check`), copied from the `order_statuses` lookup row
# each order points at ('In progress' -> in_progress, 'Completed' -> completed). Nothing is moved:
# `orders.order_status_id`, its foreign key and the `order_statuses` table stay as they are, and the app keeps
# writing `order_status_id` next to `status`.
#
# up counts first: if any order has no status id, or points at a lookup row other than the two, it stops with
# the counts and names and changes nothing.
#
# down drops only the new column and its check. It stops, changing nothing, while any order's status differs
# from what its lookup row says, since that status would exist nowhere else.
class AddStatusToOrders < ActiveRecord::Migration[8.1]
  STATUS_BY_NAME = { "In progress" => "in_progress", "Completed" => "completed" }.freeze
  CHECK = "orders_status_check"

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    refuse_unmapped_orders
    add_column :orders, :status, :string, null: false, default: "in_progress"
    execute <<~SQL.squish
      UPDATE orders SET status = 'completed' FROM order_statuses
      WHERE order_statuses.id = orders.order_status_id AND order_statuses.name = 'Completed'
    SQL
    add_check_constraint :orders, "status IN ('in_progress', 'completed')", name: CHECK, validate: false
    validate_check_constraint :orders, name: CHECK
  end

  def down
    execute "SET LOCAL lock_timeout = '5s'"
    refuse_disagreeing_orders
    remove_check_constraint :orders, name: CHECK
    remove_column :orders, :status
  end

  private

  # Names sort byte by byte (COLLATE "C"), so the message lists them in the same order on every
  # PostgreSQL build (glibc and musl order "(no status)" differently against letters).
  def refuse_unmapped_orders
    rows = select_rows(<<~SQL.squish)
      SELECT COALESCE(order_statuses.name, '(no status)'), count(*) FROM orders
      LEFT JOIN order_statuses ON order_statuses.id = orders.order_status_id
      WHERE order_statuses.name IS NULL OR order_statuses.name NOT IN (#{quoted_names})
      GROUP BY 1 ORDER BY COALESCE(order_statuses.name, '(no status)') COLLATE "C"
    SQL
    return if rows.empty?

    raise ActiveRecord::MigrationError,
          "Some orders have a status other than In progress or Completed, so nothing was changed. Settle them " \
          "with the maintainers, then run the migration again: #{rows.map { |name, count| "#{name} (#{count})" }.join(', ')}"
  end

  def refuse_disagreeing_orders
    count = select_value(<<~SQL.squish).to_i
      SELECT count(*) FROM orders LEFT JOIN order_statuses ON order_statuses.id = orders.order_status_id
      WHERE orders.status IS DISTINCT FROM (CASE order_statuses.name #{name_cases} END)
    SQL
    return if count.zero?

    raise ActiveRecord::IrreversibleMigration,
          "Not going down: #{count} order(s) have a status that differs from their order_status_id, and that " \
          "status exists nowhere else. Settle them first; nothing was changed."
  end

  def quoted_names = STATUS_BY_NAME.keys.map { |name| connection.quote(name) }.join(", ")

  def name_cases
    STATUS_BY_NAME.map { |name, status| "WHEN #{connection.quote(name)} THEN #{connection.quote(status)}" }.join(" ")
  end
end
