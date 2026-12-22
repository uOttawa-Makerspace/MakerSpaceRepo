# frozen_string_literal: true

require "rails_helper"
require "rake"
require Rails.root.join("db/migrate/20261118120100_create_order_status_settlements")

RSpec.describe "orders:status_check",
               mutant_expression: [
                 "Order.status_mismatched",
                 "Order.settle_mismatched_statuses!",
                 "Order.record_settlement",
               ] do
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
    connection.select_rows("SELECT order_id, previous_status, previous_order_status_id, new_status " \
                           "FROM archive.order_status_settlements ORDER BY id")
  end

  def in_progress_row = OrderStatus.find_by!(name: "In progress")

  # stale: completed by old code (row only); missing: completed, no row; reopened: completed, row says In progress;
  # open_no_row: in progress with no row (neither column says completed)
  def disagreeing_orders
    stale = Order.create!(user: user)
    stale.update_column(:order_status_id, completed_row.id)
    missing = Order.create!(user: user, status: :completed)
    missing.update_column(:order_status_id, nil)
    reopened = Order.create!(user: user, status: :completed)
    reopened.update_column(:order_status_id, in_progress_row.id)
    open_no_row = Order.create!(user: user)
    open_no_row.update_column(:order_status_id, nil)
    Order.create!(user: user)
    { stale: stale, missing: missing, reopened: reopened, open_no_row: open_no_row }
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

    expect { run }.to raise_error(SystemExit, /4 shop order\(s\) disagree and were not changed/)
      .and output(/order #{orders[:stale].id}: status in_progress, order_status "Completed"\n.*order #{orders[:missing].id}: status completed, order_status nil/m)
      .to_stdout
    expect(snapshot).to eq(before)
    expect(settlements).to be_empty
  end

  it "with apply, settles towards completed only, recording both old values, and never reopens an order" do
    orders = disagreeing_orders
    others = Order.where.not(id: orders.values.map(&:id)).order(:id).pluck(:id, :status, :order_status_id, :updated_at)
    open_before = orders[:open_no_row].reload.attributes

    expect { run("apply") }.to raise_error(SystemExit, /1 shop order\(s\) disagree/)
      .and output(/order #{orders[:stale].id}: status in_progress, order_status_id #{completed_row.id} -> completed.*order #{orders[:open_no_row].id}: status in_progress, order_status nil/m)
      .to_stdout

    %i[stale missing reopened].each do |key|
      order = orders[key].reload
      expect([order.status, order.order_status_id]).to eq(["completed", completed_row.id])
    end
    expect(orders[:open_no_row].reload.attributes).to eq(open_before)
    expect(settlements).to eq([
      [orders[:stale].id, "in_progress", completed_row.id, "completed"],
      [orders[:missing].id, "completed", nil, "completed"],
      [orders[:reopened].id, "completed", in_progress_row.id, "completed"]
    ])
    expect(Order.where.not(id: orders.values.map(&:id)).order(:id).pluck(:id, :status, :order_status_id, :updated_at)).to eq(others)
  end

  it "with apply twice, settles nothing more the second time" do
    stale = Order.create!(user: user)
    stale.update_column(:order_status_id, completed_row.id)

    expect { run("apply") }.to output(/status in_progress, order_status_id \d+ -> completed/).to_stdout
    Rake::Task["orders:status_check"].reenable
    expect { run("apply") }.to output(/\Ano shop order has an order_status_id that disagrees/).to_stdout
    expect(settlements.size).to eq(1)
  end
end
