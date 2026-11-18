# frozen_string_literal: true

require "rails_helper"
require "rake"
require Rails.root.join("db/migrate/20261118120100_create_order_status_settlements")

RSpec.describe "orders:status_check" do
  let(:user) { create(:user, :regular_user) }
  let(:connection) { ActiveRecord::Base.connection }
  let(:completed_row) { OrderStatus.find_by!(name: "Completed") }

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("orders:status_check")
    Rake::Task["orders:status_check"].reenable
    # db/schema.rb lists only the public schema: the record table is created inside the example's transaction.
    unless connection.select_value("SELECT to_regclass('archive.order_status_settlements')::text")
      ActiveRecord::Migration.suppress_messages { CreateOrderStatusSettlements.new.up }
    end
  end

  def run(mode = nil) = Rake::Task["orders:status_check"].invoke(*mode)

  def snapshot = Order.order(:id).pluck(:id, :status, :order_status_id, :updated_at)

  def settlements
    connection.select_rows("SELECT order_id, previous_status, new_status FROM archive.order_status_settlements ORDER BY id")
  end

  # stale: completed by old code (order_status_id only); missing: no row; reopened: lookup says In progress
  def disagreeing_orders
    stale = Order.create!(user: user)
    stale.update_column(:order_status_id, completed_row.id)
    missing = Order.create!(user: user, status: :completed)
    missing.update_column(:order_status_id, nil)
    reopened = Order.create!(user: user, status: :completed)
    reopened.update_column(:order_status_id, OrderStatus.find_by!(name: "In progress").id)
    Order.create!(user: user)
    { stale: stale, missing: missing, reopened: reopened }
  end

  it "says so when every order agrees, after each writer" do
    Order.create!(user: user)
    Order.create!(user: user, status: :completed)
    Order.create!(user: user).update!(status: :completed)

    expect { run }.to output(/no shop order has an order_status_id that disagrees/).to_stdout
  end

  it "lists the orders that disagree, or have no row, and changes nothing by default" do
    orders = disagreeing_orders
    before = snapshot

    expect { run }.to raise_error(SystemExit, /3 shop order\(s\) disagree and were not changed/)
      .and output(/order #{orders[:stale].id}: status in_progress, order_status "Completed"\n.*order #{orders[:missing].id}: status completed, order_status nil/m)
      .to_stdout
    expect(snapshot).to eq(before)
    expect(settlements).to be_empty
  end

  it "with apply, records then copies the row's value into status, leaving an order without a row listed" do
    orders = disagreeing_orders
    untouched = Order.where.not(id: [orders[:stale].id, orders[:reopened].id]).order(:id).pluck(:id, :status, :order_status_id, :updated_at)

    expect { run("apply") }.to raise_error(SystemExit, /1 shop order\(s\) disagree/)
      .and output(/order #{orders[:stale].id}: status in_progress -> completed.*order #{orders[:missing].id}: status completed, order_status nil/m)
      .to_stdout

    expect(orders[:stale].reload.status).to eq("completed")
    expect(orders[:reopened].reload.status).to eq("in_progress")
    expect(settlements).to eq([[orders[:stale].id, "in_progress", "completed"], [orders[:reopened].id, "completed", "in_progress"]])
    expect(Order.where.not(id: [orders[:stale].id, orders[:reopened].id]).order(:id).pluck(:id, :status, :order_status_id, :updated_at)).to eq(untouched)
  end

  it "with apply twice, settles nothing more the second time" do
    stale = Order.create!(user: user)
    stale.update_column(:order_status_id, completed_row.id)

    expect { run("apply") }.to output(/status in_progress -> completed/).to_stdout
    Rake::Task["orders:status_check"].reenable
    expect { run("apply") }.to output(/\Ano shop order has an order_status_id that disagrees/).to_stdout
    expect(settlements.size).to eq(1)
  end
end
