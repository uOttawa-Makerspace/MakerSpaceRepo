# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "orders:status_check" do
  let(:user) { create(:user, :regular_user) }

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("orders:status_check")
    Rake::Task["orders:status_check"].reenable
  end

  def run = Rake::Task["orders:status_check"].invoke

  def snapshot = Order.order(:id).pluck(:id, :status, :order_status_id)

  it "says so when every order agrees, after each writer" do
    Order.create!(user: user)
    Order.create!(user: user, status: :completed)
    Order.create!(user: user).update!(status: :completed)

    expect { run }.to output(/no shop order has an order_status_id that disagrees/).to_stdout
  end

  it "lists an order whose order_status_id disagrees, or is missing, and changes nothing" do
    stale = Order.create!(user: user)
    stale.update_column(:order_status_id, OrderStatus.find_by!(name: "Completed").id)
    missing = Order.create!(user: user, status: :completed)
    missing.update_column(:order_status_id, nil)
    Order.create!(user: user)
    before = snapshot

    expect { run }.to raise_error(SystemExit, /2 shop order\(s\) disagree/)
      .and output(/order #{stale.id}: status in_progress, order_status "Completed"\n.*order #{missing.id}: status completed, order_status nil/m)
      .to_stdout
    expect(snapshot).to eq(before)
  end
end
