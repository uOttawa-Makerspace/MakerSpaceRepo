# frozen_string_literal: true

require "rails_helper"

RSpec.describe OrderItem, "#submit_for_approval", type: :model,
               mutant_expression: ["OrderItem#submit_for_approval", "OrderItem#in_progress?"] do
  let(:buyer) { create(:user, :regular_user) }
  let(:order) { create(:order, :completed, user_id: buyer.id) }
  let(:item) { create(:order_item, order: order, proficient_project: create(:proficient_project)) }

  def upload(name = "RepoFile1.pdf")
    Rack::Test::UploadedFile.new(Rails.root.join("spec/support/assets", name), "application/pdf")
  end

  it "sends an item in progress for approval with the comments and files" do
    expect(item.submit_for_approval(user_comments: "done", files: [upload])).to be(true)
    expect(item.reload).to have_attributes(status: "Waiting for approval", user_comments: "done")
    expect(item.files.map { |file| file.filename.to_s }).to eq(["RepoFile1.pdf"])
    expect(item.files.first.download).to eq(upload.read.b)
  end

  ["Waiting for approval", "Awarded", "Revoked"].each do |status|
    it "refuses a #{status} item and writes nothing" do
      item.update!(status: status)
      expect(item.submit_for_approval(user_comments: "again")).to be(false)
      expect(item.errors).to be_empty
      expect(item.reload).to have_attributes(status: status, user_comments: "")
    end
  end

  it "decides on the item as it is stored now, not as the caller loaded it" do
    stale = OrderItem.find(item.id)
    expect(item.submit_for_approval(user_comments: "first")).to be(true)

    expect(stale.submit_for_approval(user_comments: "second", files: [upload])).to be(false)
    expect(item.reload).to have_attributes(status: "Waiting for approval", user_comments: "first")
    expect(item.files).not_to be_attached
  end

  it "refuses a cancelled order's item with the order error" do
    stale = OrderItem.find(item.id)
    order.cancel!(by: create(:user, :admin))

    expect(stale.submit_for_approval(user_comments: "late")).to be(false)
    expect(stale.errors).to be_added(:order, :cancelled)
    expect(item.reload).to have_attributes(status: "In progress", user_comments: "")
  end

  it "keeps the errors of attributes that do not save and writes nothing" do
    expect(item.submit_for_approval(quantity: 0)).to be(false)
    expect(item.errors).to be_present
    expect(item.reload).to have_attributes(status: "In progress", quantity: 1)
  end
end
