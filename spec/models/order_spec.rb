require "rails_helper"

RSpec.describe Order, type: :model do
  describe "Association" do
    subject { create(:order) }

    context "has_many" do
      it { should have_many(:order_items) }
      it { should have_many(:proficient_projects) }
      it { should have_many(:cc_moneys) }
    end

    context "belongs_to" do
      it { should belong_to(:user).without_validating_presence }
      it { should belong_to(:order_status).without_validating_presence }
    end
  end

  describe "#before_validation" do
    context "set_order_status" do
      it "should set the order status" do
        order = create(:order)
        expect(order.order_status.name).to eq("In progress")
      end
    end
  end

  describe "#scopes" do
    context "completed" do
      it "should return only completed orders" do
        create_list(:order, 2)
        create_list(:order, 2, :completed)
        expect(Order.completed.count).to eq(2)
      end
    end
  end

  describe "model methods" do
    context "#subtotal" do
      it "returns a completed order's stored subtotal, not a re-pricing of its items" do
        order_item = create(:order_item) # on a completed order whose stored subtotal is 50
        expect(order_item.order.reload.subtotal).to eq(50)
      end
    end

    context "#completed?" do
      it "should check if the order is completed (true)" do
        order = create(:order, :completed)
        expect(order.completed?).to be_truthy
      end

      it "should check if the order is completed (false)" do
        order = create(:order)
        expect(order.completed?).to be_falsey
      end
    end
  end
end
# ---- Chunk 8 characterization (shop): money math and state ------------------
RSpec.describe Order, type: :model,
  mutant_expression: [
    "Order*",
    "Order#completed?",
    "Order#status_name",
    "Order#cancelled?",
    "Order#cart_items",
    "Order#priced_items",
    "Order.total_of",
    "Order#change_items!",
    "Order#refund_debits!",
  ] do
  let(:user) { create(:user, :regular_user) }

  def add_item(order, cc, quantity: 1)
    order.order_items.create!(proficient_project: create(:proficient_project, cc: cc), quantity: quantity)
  end

  describe "status constants (seeded OrderStatus rows)" do
    it "ships exactly the two seeded statuses the app looks up by name" do
      expect(OrderStatus.order(:id).pluck(:name)).to eq(["In progress", "Completed"])
    end
  end

  describe "creation defaults" do
    it "defaults the status to 'In progress' when none is given" do
      order = Order.create!(user: user)
      expect(order.order_status.name).to eq("In progress")
      expect(order.completed?).to be(false)
    end

    it "keeps an explicitly given status" do
      order = Order.create!(user: user, status: :completed)
      expect(order.completed?).to be(true)
      expect(order.order_status.name).to eq("Completed")
    end

    it "allows no user (guest cart)" do
      expect(Order.new).to be_valid
    end

    it "prices an empty cart (new or saved) at 0" do
      expect(Order.new.subtotal).to eq(0)
      expect(Order.create!.reload.subtotal).to eq(0)
    end
  end

  describe "#subtotal (live for an open cart, stored for any other order)" do
    it "sums quantity * unit_price over the items" do
      order = Order.create!(user: user)
      add_item(order, 10, quantity: 2)
      add_item(order, 15)
      expect(order.reload.subtotal).to eq(35)
    end

    it "never writes the subtotal column for an open cart (saving it writes nothing; only checkout! stores it)" do
      order = Order.create!(user: user)
      add_item(order, 10)
      order.save!
      expect(order.reload[:subtotal]).to be_nil
      expect(order.subtotal).to eq(10)
    end

    it "has no total while an item can no longer be bought (never counts it as 0)" do
      order = Order.create!(user: user)
      add_item(order, 15)
      item = add_item(order, 10)
      item.update_column(:quantity, 0)
      expect(order.reload.subtotal).to be_nil
      expect(order.checkout_lines).to be_nil
    end

    it "is ONE pricing: the cart total, the pre-check total and the charge agree; checkout stores it once" do
      order = Order.create!(user: user)
      add_item(order, 10, quantity: 2)
      add_item(order, 15)
      lines, total = order.checkout_lines
      expect(total).to eq(35)
      expect(lines.sum(&:last)).to eq(35)
      expect(order.subtotal).to eq(35)
      CcMoney.create!(user: user, cc: 100)
      expect(Order.checkout!(order, user).first).to eq(:completed)
      expect(order.reload[:subtotal]).to eq(35)
      expect(order.total).to eq(35)
    end

    it "shows a completed order's stored subtotal (the amount charged), never re-priced" do
      order = Order.create!(user: user)
      item = add_item(order, 10)
      CcMoney.create!(user: user, cc: 100)
      Order.checkout!(order, user)
      item.update_column(:quantity, 0) # now invalid: re-pricing would say nil
      item.proficient_project.update!(cc: 99)
      completed = Order.find(order.id)
      expect(completed.subtotal).to eq(10)
      expect(completed.total).to eq(10)
    end

    it "uses the item's frozen unit_price, not the project's live cc" do
      order = Order.create!(user: user)
      item = add_item(order, 10)
      item.proficient_project.update!(cc: 99)
      expect(order.reload.subtotal).to eq(10)
    end
  end

  describe "#completed?" do
    it "answers from the status column, also for an order without a status row" do
      order = Order.create!(user: user)
      order.update_column(:order_status_id, nil)
      expect(order.reload.completed?).to be(false)
      expect(order.in_progress?).to be(true)
    end
  end

  describe "status and order_status_id" do
    def agreement(order)
      order.reload
      [order.status, order.order_status&.name, order.status_name]
    end

    it "starts a new order in progress, with the In progress row" do
      expect(agreement(Order.create!(user: user))).to eq(["in_progress", "In progress", "In progress"])
      expect(Order.new).to be_in_progress
    end

    it "writes the matching row with every status change" do
      order = Order.create!(user: user, status: :completed)
      expect(agreement(order)).to eq(["completed", "Completed", "Completed"])

      order.update!(status: :in_progress)
      expect(agreement(order)).to eq(["in_progress", "In progress", "In progress"])

      order.update!(status: :completed)
      expect(agreement(order)).to eq(["completed", "Completed", "Completed"])
    end

    it "leaves order_status_id alone on a save that does not change the status" do
      order = Order.create!(user: user)
      order.update_column(:order_status_id, OrderStatus.find_by!(name: "Completed").id)
      order.reload.update!(total: 3)
      expect(order.reload.order_status.name).to eq("Completed")
    end

    it "takes the status, not a given row, for a new order" do
      order = Order.create!(user: user, order_status: OrderStatus.find_by!(name: "Completed"))
      expect(agreement(order)).to eq(["in_progress", "In progress", "In progress"])
    end

    it "writes completed with the Completed row at checkout" do
      order = Order.create!(user: user)
      add_item(order, 10)
      CcMoney.create!(user: user, cc: 10)
      outcome, = Order.checkout!(order, user)
      expect(outcome).to eq(:completed)
      expect(agreement(order)).to eq(["completed", "Completed", "Completed"])
    end

    it "answers :invalid at checkout when the order does not save, debiting and writing nothing",
       mutant_expression: ["Order*", "Order.checkout!"] do
      order = Order.create!(user: user)
      add_item(order, 10)
      CcMoney.create!(user: user, cc: 10)
      allow_any_instance_of(Order).to receive(:save).and_return(false)

      outcome, returned, kits = Order.checkout!(order, user)

      expect([outcome, returned.id, kits]).to eq([:invalid, order.id, []])
      expect(CcMoney.where(order_id: order.id)).to be_empty
      expect(ProjectKit.where(user_id: user.id)).to be_empty
      expect(agreement(order)).to eq(["in_progress", "In progress", "In progress"])
    end

    it "refuses another status with a validation error, writing no row" do
      order = Order.new(user: user, status: "cancelled")
      expect(order.save).to be(false)
      expect(order.errors[:status]).to be_present
      expect(order.order_status).to be_nil
      expect(order.status_name).to be_nil
    end

    # Old code (an old container after the migration, or a code rollback) completes an order by writing only
    # order_status_id, leaving status in_progress.
    describe "when old code completed the order (status stale)" do
      let!(:stale) do
        order = Order.create!(user: user)
        add_item(order, 10)
        order.update_column(:order_status_id, OrderStatus.find_by!(name: "Completed").id)
        order.reload
      end

      it "is completed, not an open cart, in every reader" do
        expect(stale).to be_completed
        expect(stale).not_to be_in_progress
        expect(Order.completed).to contain_exactly(stale)
        expect(OrderItem.completed_order.map(&:order_id)).to eq([stale.id])
        expect(user.open_cart).to be_nil
        expect(stale.subtotal).to eq(stale[:subtotal])
        expect(stale.status_name).to eq("Completed")
      end

      it "is refused as already completed at checkout: nothing debited" do
        CcMoney.create!(user: user, cc: 50)
        expect(Order.checkout!(stale, user).first).to eq(:already_completed)
        expect(CcMoney.where(order_id: stale.id)).to be_empty
        expect(stale.reload.status).to eq("in_progress")
      end

      it "refuses item changes as a closed cart" do
        expect { stale.change_items! { raise "not reached" } }.to raise_error(Order::CartClosed)
      end
    end

    it "is completed when only status says so (row missing)" do
      order = Order.create!(user: user, status: :completed)
      order.update_column(:order_status_id, nil)
      expect(order.reload).to be_completed
      expect(Order.completed).to contain_exactly(order)
    end

    it "is held by the database to in_progress or completed" do
      order = Order.create!(user: user)
      expect { order.update_column(:status, "cancelled") }
        .to raise_error(ActiveRecord::StatementInvalid, /orders_status_check/)
    end
  end

  describe "dependent destroy" do
    it "refuses to destroy an order that has CC money rows: the order, its items and every row stay" do
      order = Order.create!(user: user)
      add_item(order, 10)
      CcMoney.create!(user: user, cc: -10, order: order)
      CcMoney.create!(user: user, cc: 5)
      expect { expect(order.destroy).to be(false) }
        .to not_change(Order, :count).and not_change(OrderItem, :count).and not_change(CcMoney, :count)
      expect(order.errors[:base]).to be_present
    end

    it "destroys an order with items and no CC money rows" do
      order = Order.create!(user: user)
      add_item(order, 10)
      expect { order.destroy }.to change(Order, :count).by(-1).and change(OrderItem, :count).by(-1)
    end
  end

  describe ".completed scope" do
    it "selects the orders whose status is completed" do
      create(:order)
      done = create(:order, :completed)
      expect(Order.completed).to contain_exactly(done)
    end
  end
end

RSpec.describe OrderItem, "project is fixed once created", type: :model do
  it "cannot change proficient_project_id on a persisted item, by any path" do
    order = Order.create!(user: create(:user, :regular_user))
    item = order.order_items.create!(proficient_project: create(:proficient_project, cc: 10), quantity: 1)
    other = create(:proficient_project, cc: 400)
    expect { item.update(proficient_project_id: other.id) }.to raise_error(ActiveRecord::ReadonlyAttributeError)
    expect { item.update_column(:proficient_project_id, other.id) }.to raise_error(ActiveRecord::ActiveRecordError)
    expect(item.reload.proficient_project_id).not_to eq(other.id)
  end

  describe "User#open_cart" do
    let(:user) { create(:user, :regular_user) }

    it "is nil without orders" do
      expect(user.open_cart).to be_nil
    end

    it "is the latest order while it is in progress" do
      cart = Order.create!(user: user)
      expect(user.open_cart).to eq(cart)
    end

    it "is nil when the latest order is completed" do
      Order.create!(user: user, status: :completed)
      expect(user.open_cart).to be_nil
    end
  end
end
