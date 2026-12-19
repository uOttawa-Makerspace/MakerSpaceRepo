# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261118120000_add_status_to_orders")

# DDL is transactional in PostgreSQL, so each example takes the column off, writes orders in the old shape with
# SQL and runs the migration inside the example's transaction; everything rolls back.
RSpec.describe AddStatusToOrders do
  let(:connection) { ActiveRecord::Base.connection }
  let(:in_progress_id) { OrderStatus.find_by!(name: "In progress").id }
  let(:completed_id) { OrderStatus.find_by!(name: "Completed").id }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
    Order.reset_column_information
  end

  def insert(status_id)
    connection.select_value(<<~SQL.squish)
      INSERT INTO orders (order_status_id, subtotal, total, created_at, updated_at)
      VALUES (#{status_id || 'NULL'}, 5, 5, '2026-01-05 10:00', '2026-01-06 11:00') RETURNING id
    SQL
  end

  def rows = connection.select_rows("SELECT * FROM orders ORDER BY id")

  def old_columns
    connection.select_rows("SELECT id, user_id, order_status_id, subtotal, total, created_at, updated_at FROM orders ORDER BY id")
  end

  def statuses = connection.select_rows("SELECT id, status FROM orders ORDER BY id").to_h

  def old_shape_rows
    migrate(:down)
    { open: insert(in_progress_id), done: insert(completed_id) }
  end

  it "copies each order's status from its lookup row and leaves every old column as it was" do
    ids = old_shape_rows
    before = old_columns

    migrate(:up)

    expect(statuses).to eq(ids[:open] => "in_progress", ids[:done] => "completed")
    expect(old_columns).to eq(before)
    expect(connection.columns(:orders).find { |c| c.name == "status" }).to have_attributes(null: false, default: "in_progress")
  end

  it "refuses a status outside the two" do
    ids = old_shape_rows
    migrate(:up)
    expect { connection.execute("UPDATE orders SET status = 'cancelled' WHERE id = #{ids[:open]}") }
      .to raise_error(ActiveRecord::StatementInvalid, /orders_status_check/)
  end

  it "stops before changing anything when an order has no status or another lookup row" do
    migrate(:down)
    insert(nil)
    insert(OrderStatus.create!(name: "Cancelled").id)
    before = rows

    expect { migrate(:up) }.to raise_error(ActiveRecord::MigrationError, /\(no status\) \(1\), Cancelled \(1\)/)
    expect(connection.column_exists?(:orders, :status)).to be(false)
    expect(rows).to eq(before)
  end

  it "goes down to exactly the old rows, and comes up again the same way" do
    old_shape_rows
    before = rows
    migrate(:up)
    first = statuses

    migrate(:down)
    expect(connection.column_exists?(:orders, :status)).to be(false)
    expect(connection.check_constraints(:orders).map(&:name)).not_to include("orders_status_check")
    expect(rows).to eq(before)

    migrate(:up)
    expect(statuses).to eq(first)
  end

  it "refuses to go down while a status differs from its lookup row, and changes nothing" do
    ids = old_shape_rows
    migrate(:up)
    connection.execute("UPDATE orders SET status = 'completed' WHERE id = #{ids[:open]}")
    before = rows

    expect { migrate(:down) }.to raise_error(ActiveRecord::IrreversibleMigration, /1 order\(s\)/)
    expect(rows).to eq(before)
  end
end
