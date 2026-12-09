# frozen_string_literal: true

require "rails_helper"

# The orders page as shoppers and admins see it: the status column, which orders are listed, and the
# open cart shown as "Open" in the admin list.
RSpec.describe "Orders page status column", type: :request, mutant_expression: "OrdersController*" do
  let(:shopper) { create(:user, :volunteer_with_dev_program) }
  let(:admin) { create(:user, :admin) }

  before { block_external_http! }

  def status_cells
    Nokogiri::HTML(response.body).css("table tbody tr").map { |row| row.css("td").map { |td| td.text.strip } }
  end

  it "lists only the shopper's completed orders, each with the status Completed" do
    create(:order, :completed, user: shopper, subtotal: 30, total: 30)
    create(:order, user: shopper)
    create(:order, :completed, user: admin)
    shop_log_in!(shopper)

    get orders_path

    expect(response).to have_http_status(:ok)
    rows = status_cells
    expect(rows.size).to eq(1)
    expect(rows.first[3]).to eq("Completed")
    expect(rows.first[2]).to eq("30.0")
    expect(response.body).not_to include("All Orders")
  end

  it "shows a shopper with no completed order the empty message" do
    create(:order, user: shopper)
    shop_log_in!(shopper)

    get orders_path

    expect(response.body).to include("You have no orders.")
  end

  it "shows admins every order, an open cart as In progress with an Open subtotal" do
    create(:order, :completed, user: shopper, subtotal: 20, total: 20)
    create(:order, user: shopper)
    shop_log_in!(admin)

    get orders_path

    all_rows = Nokogiri::HTML(response.body).css("table").last.css("tbody tr").map do |row|
      row.css("td").map { |td| td.text.strip }
    end
    statuses = all_rows.map { |cells| cells[4] }
    expect(statuses).to contain_exactly("Completed", "In progress")
    expect(all_rows.map { |cells| cells[3] }).to contain_exactly("Open", "20.0")
  end

  it "shows an order old code completed (order_status_id only) as Completed, in both lists" do
    stale = create(:order, user: admin, subtotal: 15, total: 15)
    stale.update_column(:order_status_id, OrderStatus.find_by!(name: "Completed").id)
    shop_log_in!(admin)

    get orders_path

    tables = Nokogiri::HTML(response.body).css("table")
    mine = tables.first.css("tbody tr").map { |row| row.css("td").map { |td| td.text.strip } }
    all = tables.last.css("tbody tr").map { |row| row.css("td").map { |td| td.text.strip } }
    expect(mine.map { |cells| [cells[2], cells[3]] }).to eq([["15.0", "Completed"]])
    expect(all.map { |cells| [cells[3], cells[4]] }).to eq([["15.0", "Completed"]])
  end
end
