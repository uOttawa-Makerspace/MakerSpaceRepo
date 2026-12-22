# frozen_string_literal: true

require "rails_helper"

RSpec.describe OrderItem, "#reject!", type: :model do
  let(:buyer) { create(:user, :regular_user) }
  let(:admin) { create(:user, :admin) }
  let(:order) { create(:order, :completed, user_id: buyer.id) }
  let(:item) do
    create(:order_item, order: order, proficient_project: create(:proficient_project), status: "Waiting for approval")
  end

  it "revokes a waiting submission of a standing order and applies the attributes" do
    expect(item.reject!(admin_comments: "not enough")).to be(true)
    expect(item.reload).to have_attributes(status: "Revoked", admin_comments: "not enough")
  end

  it "refuses a cancelled order's submission with the order error and changes nothing" do
    order.cancel!(by: admin)
    expect(item.reject!(admin_comments: "x")).to be(false)
    expect(item.errors).to be_added(:order, :cancelled)
    expect(item.reload).to have_attributes(status: "Waiting for approval", admin_comments: "")
  end

  it "refuses a submission that is not waiting and changes nothing" do
    item.update!(status: "Awarded")
    expect(item.reject!(admin_comments: "x")).to be(false)
    expect(item.errors).to be_empty
    expect(item.reload).to have_attributes(status: "Awarded", admin_comments: "")
  end

  it "raises for attributes that do not save and leaves the item waiting" do
    expect { item.reject!(quantity: 0) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(item.reload.status).to eq("Waiting for approval")
  end

  it "decides on the submission as it is stored now, not as the caller loaded it" do
    stale = OrderItem.find(item.id)
    item.update!(status: "Awarded")

    expect(stale.reject!(admin_comments: "x")).to be(false)
    expect(item.reload.status).to eq("Awarded")
  end

  it "needs no attributes" do
    expect(item.reject!).to be(true)
    expect(item.reload.status).to eq("Revoked")
  end
end
