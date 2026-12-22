# frozen_string_literal: true

require "rails_helper"

# What an order is (completed, cancelled, which status it shows), what checkout returns for each way it can end, and
# the status check that lists and settles the orders whose two status columns disagree. The charge and the rows a
# checkout writes are pinned end to end in shop_cart_checkout_request_spec.rb and cc_wallet_race_spec.rb.
RSpec.describe Order, "state and checkout", type: :model,
                                            mutant_expression: ["Order#completed?", "Order#status_name", "Order#cancelled?", "Order#cart_items",
                                                                "Order#change_items!", "Order#refund_debits!", "Order#cancel!",
                                                                "Order.checkout!", "Order.checkout_blocker", "Order.create_project_kits!",
                                                                "Order.status_mismatched", "Order.settle_mismatched_statuses!",
                                                                "Order.record_settlement", "Order.total_of", "Order#priced_items"] do
  let(:user) { create(:user, :regular_user) }
  let(:completed_row) { OrderStatus.find_by!(name: "Completed") }
  let(:in_progress_row) { OrderStatus.find_by!(name: "In progress") }

  def add_item(order, cc, quantity: 1, **project_attributes)
    order.order_items.create!(proficient_project: create(:proficient_project, cc: cc, **project_attributes), 
quantity: quantity)
  end

  def credit(account, cc) = CcMoney.create!(user: account, cc: cc)

  describe "#completed?, #in_progress? and #status_name" do
    it "is completed when either column says so, and shows Completed" do
      by_status = Order.create!(user: user, status: :completed)
      by_status.update_column(:order_status_id, nil)
      by_row = Order.create!(user: user)
      by_row.update_column(:order_status_id, completed_row.id)

      [by_status, by_row].each do |order|
        order.reload
        expect([order.completed?, order.in_progress?, order.status_name]).to eq([true, false, "Completed"])
      end
    end

    it "is in progress when neither column says completed, also with a row that says In progress for a completed status" do
      open = Order.create!(user: user)
      reopened = Order.create!(user: user, status: :completed)
      reopened.update_column(:order_status_id, in_progress_row.id)

      expect([open.reload.completed?, open.status_name]).to eq([false, "In progress"])
      expect([reopened.reload.completed?, reopened.status_name]).to eq([true, "Completed"]) # the status column says so
    end

    it "shows Cancelled for a cancelled order and answers cancelled? with true or false" do
      order = Order.create!(user: user, status: :completed)
      expect(order.cancelled?).to be(false)
      expect(order.status_name).to eq("Completed")

      order.update!(cancelled_at: Time.zone.local(2026, 11, 3, 12), cancelled_by: create(:user, :admin))

      expect(order.cancelled?).to be(true)
      expect(order.status_name).to eq("Cancelled")
      expect(order.status).to eq("completed")
    end
  end

  describe "#cart_items and #priced_items" do
    it "gives the items of a new cart as they are, and an array for a stored one" do
      cart = Order.new(user: user)
      item = cart.order_items.build(proficient_project: create(:proficient_project, cc: 4), quantity: 2)

      expect(cart.cart_items).to eq([item])
      expect(cart.priced_items).to eq([[item, 8]])

      stored = Order.create!(user: user)
      add_item(stored, 5)
      expect(stored.cart_items).to be_an(Array)
      expect(stored.cart_items.map(&:class)).to eq([OrderItem])
      expect(stored.priced_items.map(&:last)).to eq([5])
    end

    it "loads the projects and files of every item at once, so pricing the cart asks the database nothing more" do
      cart = Order.create!(user: user)
      2.times { add_item(cart, 5) }
      items = Order.find(cart.id).cart_items

      queries = []
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
        queries << payload[:sql] unless payload[:name] == "SCHEMA"
      end
      begin
        items.each { |item| [item.proficient_project.cc, item.files.attached?] }
      ensure
        ActiveSupport::Notifications.unsubscribe(subscriber)
      end

      expect(items.size).to eq(2)
      expect(queries).to be_empty
    end

    it "prices an item that can no longer be bought as nil and the total of such a cart as nil, never 0" do
      cart = Order.create!(user: user)
      item = add_item(cart, 5)
      item.update_column(:quantity, 0)

      expect(cart.reload.priced_items.map(&:last)).to eq([nil])
      expect(described_class.total_of(cart.priced_items)).to be_nil
      expect(described_class.total_of([[item, 3], [item, 4]])).to eq(7)
      expect(described_class.total_of([])).to eq(0)
    end
  end

  describe "#change_items!" do
    it "yields a cart that is not saved yet as it is" do
      cart = Order.new(user: user)
      expect { |block| cart.change_items!(&block) }.to yield_with_args(cart)
    end

    it "yields the stored cart, and refuses a cart that was checked out meanwhile, carrying it" do
      cart = Order.create!(user: user)
      expect { |block| cart.change_items!(&block) }.to yield_with_args(cart)

      cart.update_column(:status, "completed")
      expect { cart.change_items! { raise "must not run" } }.to raise_error(Order::CartClosed) { |error|
        expect(error.order).to eq(cart)
        expect(error.message).to eq("order #{cart.id} is no longer in progress")
      }
    end

    it "refuses to run inside a caller's transaction, naming itself" do
      cart = Order.create!(user: user)
      expect { ApplicationRecord.transaction { cart.change_items! { nil } } }
        .to raise_error(ArgumentError, "Order#change_items! must run as its own transaction")
    end
  end

  describe "#cancel!" do
    let(:admin) { create(:user, :admin) }

    it "refuses to run inside a caller's transaction, naming itself" do
      order = Order.create!(user: user, status: :completed)
      expect { ApplicationRecord.transaction { order.cancel!(by: admin) } }
        .to raise_error(ArgumentError, "Order#cancel! must run as its own transaction")
    end

    it "cancels an order whose user is gone, without a wallet to lock" do
      order = Order.create!(user: nil, status: :completed)
      expect(order.cancel!(by: admin)).to eq(:cancelled)
      expect(order.reload.cancelled_by).to eq(admin)
    end

    it "gives each debit back to the user of that debit, and never refunds a credit or a free row" do
      other = create(:user, :regular_user)
      project = create(:proficient_project, cc: 10)
      order = Order.create!(user: user, status: :completed)
      CcMoney.create!(user: other, cc: -10, order: order, proficient_project: project)
      CcMoney.create!(user: user, cc: 0, order: order, proficient_project: project)
      CcMoney.create!(user: user, cc: 7, order: order)

      expect(order.cancel!(by: admin)).to eq(:cancelled)

      expect(order.cc_moneys.order(:id).pluck(:user_id, 
:cc)).to eq([[other.id, -10], [user.id, 0], [user.id, 7], [other.id, 10]])
    end
  end

  describe ".checkout!" do
    before { credit(user, 100) }

    def checkout(order) = described_class.checkout!(order, user)

    it "completes the cart for the user, stores the charged total, debits each line and returns the order and the kit projects" do
      order = Order.create!(user: create(:user, :regular_user))
      add_item(order, 10, quantity: 2)
      kit = add_item(order, 15, has_project_kit: true)

      outcome, completed, kit_ids = checkout(order)

      expect(outcome).to eq(:completed)
      expect(completed).to eq(order)
      expect(kit_ids).to eq([kit.proficient_project_id])
      expect(completed.reload).to have_attributes(user_id: user.id, status: "completed", total: 35, cancelled_at: nil)
      expect(completed[:subtotal]).to eq(35)
      expect(completed.cc_moneys.order(:cc).pluck(:user_id, :cc)).to eq([[user.id, -20], [user.id, -15]])
      expect(ProjectKit.where(proficient_project_id: kit.proficient_project_id).pluck(:user_id, 
:delivered)).to eq([[user.id, false]])
      expect(user.get_total_cc).to eq(65)
    end

    it "refuses an empty cart, saved or not, and writes nothing" do
      saved = Order.create!(user: user)

      [saved, Order.new(user: user)].each do |cart|
        expect(checkout(cart)).to eq([:empty, cart, []])
      end
      expect(saved.reload).to be_in_progress
      expect(user.get_total_cc).to eq(100)
    end

    it "answers :already_completed with the order as found, and debits nothing" do
      order = Order.create!(user: user)
      add_item(order, 10)
      order.update!(status: :completed)

      outcome, found, kit_ids = checkout(order)

      expect([outcome, found.id, kit_ids]).to eq([:already_completed, order.id, []])
      expect(user.get_total_cc).to eq(100)
    end

    it "refuses a cart with an item that can no longer be bought, returning the order, and writes nothing" do
      order = Order.create!(user: user)
      add_item(order, 10).update_column(:quantity, 0)

      outcome, found, kit_ids = checkout(order)

      expect([outcome, found.id, kit_ids]).to eq([:invalid_items, order.id, []])
      expect(order.reload).to be_in_progress
      expect(user.get_total_cc).to eq(100)
    end

    it "answers :invalid, writing no debit, when the order does not save" do
      order = Order.new(user: user)
      order.order_items.build(proficient_project: create(:proficient_project, cc: 10), quantity: 1)
      allow(order).to receive(:save).and_return(false)

      expect(checkout(order)).to eq([:invalid, order, []])
      expect(CcMoney.where(user: user).count).to eq(1)
    end

    it "refuses to run inside a caller's transaction, naming itself" do
      order = Order.create!(user: user)
      add_item(order, 10)
      expect { ApplicationRecord.transaction { checkout(order) } }
        .to raise_error(ArgumentError, "Order.checkout! must run as its own transaction")
    end
  end

  describe ".status_mismatched and .settle_mismatched_statuses!" do
    let(:connection) { ActiveRecord::Base.connection }

    before do
      # db/schema.rb lists only the public schema: the record table is created inside the example's transaction.
      unless connection.select_value("SELECT to_regclass('archive.order_status_settlements')::text")
        require Rails.root.join("db/migrate/20261118120100_create_order_status_settlements")
        ActiveRecord::Migration.suppress_messages { CreateOrderStatusSettlements.new.up }
      end
    end

    let!(:agreeing_open) { Order.create!(user: user) }
    let!(:agreeing_completed) { Order.create!(user: user, status: :completed) }
    let!(:stale) { Order.create!(user: user).tap { |order| order.update_column(:order_status_id, completed_row.id) } }
    let!(:missing_row) { Order.create!(user: user, status: :completed).tap { |order|
 order.update_column(:order_status_id, nil) } }
    let!(:reopened) { Order.create!(user: user, status: :completed).tap { |order|
 order.update_column(:order_status_id, in_progress_row.id) } }
    let!(:open_without_row) { Order.create!(user: user).tap { |order| order.update_column(:order_status_id, nil) } }

    def settlements
      connection.select_rows("SELECT order_id, previous_status, previous_order_status_id, new_status " \
                             "FROM archive.order_status_settlements ORDER BY order_id")
    end

    it "lists the orders whose row names another status than their status column, or none" do
      expect(described_class.status_mismatched).to contain_exactly(stale, missing_row, reopened, open_without_row)
    end

    it "settles towards completed only, recording both old values, and returns what it settled by id" do
      settled = described_class.settle_mismatched_statuses!

      expect(settled).to eq([[stale.id, "in_progress", completed_row.id], [missing_row.id, "completed", nil],
                             [reopened.id, "completed", in_progress_row.id]].sort_by(&:first))
      expect([stale, missing_row, reopened].map { |order| order.reload.then { |o| [o.status, o.order_status_id] } })
        .to all(eq(["completed", completed_row.id]))
      expect(open_without_row.reload).to have_attributes(status: "in_progress", order_status_id: nil)
      expect(settlements).to eq(settled.map { |id, old_status, old_row| [id, old_status, old_row, "completed"] })
      expect(described_class.settle_mismatched_statuses!).to eq([])
    end

    it "records nothing when a record cannot be written: the settlements of the other orders are rolled back with it" do
      calls = 0
      allow(described_class).to receive(:record_settlement).and_wrap_original do |original, *args|
        calls += 1
        raise ActiveRecord::StatementInvalid, "boom" if calls == 2

        original.call(*args)
      end

      expect { described_class.settle_mismatched_statuses! }.to raise_error(ActiveRecord::StatementInvalid)

      expect(settlements).to be_empty
      expect(stale.reload.status).to eq("in_progress")
    end
  end
end
