# frozen_string_literal: true

require "rails_helper"

RSpec.describe Order, "#cancel!", mutant_expression: ["Order#cancel!", "Order#refund_debits!"] do
  include ActiveSupport::Testing::TimeHelpers

  let(:buyer) { create(:user, :regular_user) }
  let(:admin) { create(:user, :admin) }
  let(:project) { create(:proficient_project, cc: 10) }
  let!(:order) do
    create(:order, :completed, user: buyer).tap do |o|
      create(:order_item, order: o, proficient_project: project)
      CcMoney.create!(user: buyer, cc: 100)
      CcMoney.create!(user: buyer, cc: -10, order: o, proficient_project: project)
      CcMoney.create!(user: buyer, cc: -5, order: o)
    end
  end

  it "gives each debit back with a new row, keeps the old rows and records who and when" do
    freeze_time do
      expect(order.cancel!(by: admin)).to eq(:cancelled)
      expect(order.reload.cancelled_at).to eq(Time.current)
    end
    expect(order.cancelled_by).to eq(admin)
    expect(order.cc_moneys.order(:id).pluck(:cc)).to eq([-10, -5, 10, 5])
    expect(order.cc_moneys.where(cc: 10).first.proficient_project).to eq(project)
    expect(buyer.get_total_cc).to eq(100)
    expect(order.order_items.count).to eq(1)
  end

  it "is idempotent: the second call refunds nothing" do
    order.cancel!(by: admin)
    expect { expect(order.cancel!(by: create(:user, :admin))).to eq(:already_cancelled) }.not_to change(CcMoney, :count)
    expect(order.reload.cancelled_by).to eq(admin)
  end

  it "refunds nothing to a second admin still holding the order as it was before the first one cancelled it" do
    stale = Order.find(order.id)
    Order.find(order.id).cancel!(by: admin)

    expect { expect(stale.cancel!(by: create(:user, :admin))).to eq(:already_cancelled) }.not_to change(CcMoney, :count)
    expect(order.reload.cancelled_by).to eq(admin)
  end

  it "refuses an open cart and writes nothing" do
    cart = create(:order, user: buyer)
    expect { expect(cart.cancel!(by: admin)).to eq(:not_completed) }.not_to change(CcMoney, :count)
    expect(cart.reload.cancelled_at).to be_nil
  end

  it "cannot be destroyed while it has CC money rows" do
    expect(order.destroy).to be(false)
    expect(Order.exists?(order.id)).to be(true)
    expect(CcMoney.where(order_id: order.id).count).to eq(2)
  end

  it "is cancellable only by an admin" do
    expect(order.cancellable_by?(admin)).to be(true)
    expect([buyer, User.new, create(:user, :staff)].map { |u| order.cancellable_by?(u) }).to all(be(false))
  end

  it "is cancellable? while placed and not yet cancelled" do
    expect(order).to be_cancellable
    expect(create(:order, user: buyer)).not_to be_cancellable
    order.cancel!(by: admin)
    expect(order).not_to be_cancellable
  end

  it "cancels an order whose user is gone, refunding the rows it has" do
    CcMoney.where(order_id: order.id).update_all(user_id: nil)
    order.update_columns(user_id: nil)
    expect(order.cancel!(by: admin)).to eq(:cancelled)
    expect(order.cc_moneys.where(cc: 1..).count).to eq(2)
  end

  describe "who cancelled" do
    it "refuses to destroy a user who cancelled an order, with a message, and keeps the user and the order" do
      order.cancel!(by: admin)
      expect(admin.destroy).to be(false)
      expect(admin.errors[:base].join).to match(/cancelled/i)
      expect(User.unscoped.exists?(admin.id)).to be(true)
      expect(order.reload.cancelled_by_id).to eq(admin.id)
    end

    it "still destroys a user who only owns a cancelled order (their money rows go first)" do
      order.cancel!(by: admin)
      expect { buyer.destroy }.to change(User, :count).by(-1)
      expect(Order.exists?(order.id)).to be(false)
    end
  end
end
