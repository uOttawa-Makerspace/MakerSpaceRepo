# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261118120100_create_order_status_settlements")

# DDL is transactional in PostgreSQL: each example runs the migration inside its transaction; everything rolls back.
RSpec.describe CreateOrderStatusSettlements do
  let(:connection) { ActiveRecord::Base.connection }

  def migrate(direction) = ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }

  def table? = connection.select_value("SELECT to_regclass('archive.order_status_settlements')::text").present?

  before { migrate(:down) if table? }

  it "adds the record table and changes no order" do
    order = create(:order)
    before = Order.order(:id).pluck(:id, :status, :order_status_id, :updated_at)

    migrate(:up)

    expect(table?).to be(true)
    expect(Order.order(:id).pluck(:id, :status, :order_status_id, :updated_at)).to eq(before)
    expect(order.reload).to be_in_progress
  end

  it "goes down while the table is empty, and comes up again" do
    migrate(:up)
    migrate(:down)
    expect(table?).to be(false)
    migrate(:up)
    expect(table?).to be(true)
  end

  it "refuses to go down while a settlement is recorded, and changes nothing" do
    migrate(:up)
    connection.execute("INSERT INTO archive.order_status_settlements (order_id, previous_status, new_status) " \
                       "VALUES (1, 'in_progress', 'completed')")

    expect { migrate(:down) }.to raise_error(ActiveRecord::IrreversibleMigration, /1 settled order status/)
    expect(connection.select_value("SELECT count(*) FROM archive.order_status_settlements").to_i).to eq(1)
  end
end
