# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261214100000_add_cancellation_to_orders")

# DDL is transactional in PostgreSQL: each example runs the migration inside its transaction.
RSpec.describe AddCancellationToOrders do
  let(:connection) { ActiveRecord::Base.connection }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
    Order.reset_column_information
  end

  it "adds the two columns and rolls back to the old shape without touching order rows" do
    order = create(:order, :completed)
    migrate(:down)
    expect(connection.column_exists?(:orders, :cancelled_at)).to be(false)
    expect(connection.column_exists?(:orders, :cancelled_by_id)).to be(false)
    before = connection.select_rows("SELECT * FROM orders ORDER BY id")

    migrate(:up)

    expect(connection.select_value("SELECT cancelled_at FROM orders WHERE id = #{order.id}")).to be_nil
    expect(connection.select_value("SELECT cancelled_by_id FROM orders WHERE id = #{order.id}")).to be_nil
    expect(connection.select_rows("SELECT id FROM orders ORDER BY id")).to eq(before.map { |row| [row.first] })
    expect(connection.foreign_keys(:orders).map(&:column)).to include("cancelled_by_id")
  end

  it "validates the foreign key to the users" do
    migrate(:down)
    migrate(:up)
    expect(connection.foreign_keys(:orders).find { |key| key.column == "cancelled_by_id" }.validated?).to be(true)
  end

  it "refuses to go down while an order is cancelled, and changes nothing" do
    admin = create(:user, :admin)
    order = create(:order, :completed)
    CcMoney.create!(user: order.user, cc: -10, order: order) if order.user
    order.update!(cancelled_at: Time.current, cancelled_by: admin)
    before = connection.select_rows("SELECT * FROM orders ORDER BY id")

    expect { migrate(:down) }.to raise_error(ActiveRecord::IrreversibleMigration, /1 order\(s\) are cancelled/)
    expect(connection.column_exists?(:orders, :cancelled_at)).to be(true)
    expect(connection.select_rows("SELECT * FROM orders ORDER BY id")).to eq(before)
  end

  it "goes down and up cleanly when no order is cancelled" do
    create(:order, :completed)
    old_columns = "SELECT id, user_id, status, subtotal, total, order_status_id, created_at FROM orders ORDER BY id"
    before = connection.select_rows(old_columns)
    migrate(:down)
    expect(connection.select_rows(old_columns)).to eq(before)
    migrate(:up)
    expect(connection.select_rows(old_columns)).to eq(before)
  end
end
