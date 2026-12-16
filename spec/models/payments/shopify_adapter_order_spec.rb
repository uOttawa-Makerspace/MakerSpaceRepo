# frozen_string_literal: true

require "rails_helper"

# One Shopify order payload (as delivered, or as ProcessedOrder stored it) read as a PaymentEvent.
RSpec.describe Payments::ShopifyAdapter::Order do
  include ActiveSupport::Testing::TimeHelpers

  def event(hook, topic: "orders/paid", received_at: nil)
    described_class.new(hook, topic: topic, received_at: received_at).event
  end

  def references(tags) = event({ "id" => 1, "tags" => tags }).references

  it "keeps the payload and the topic it was read with" do
    order = described_class.new({ "id" => 1 }, topic: "orders/fulfilled")
    expect([order.hook, order.topic]).to eq([{ "id" => 1 }, "orders/fulfilled"])
  end

  it "is a Shopify payment event" do
    expect(event({ "id" => 1 }).provider).to eq("shopify")
  end

  it "gives the order id it was read with" do
    expect(described_class.new({ "id" => 900 }, topic: "orders/paid").id).to eq("900")
  end

  describe "the event of each topic" do
    { "orders/paid" => ["900", false, false], "orders/fulfilled" => ["900/fulfilled", true, false],
      "orders/cancelled" => ["900/cancelled", false, true] }.each do |topic, (ref, cash, cancelled)|
      it "keys an #{topic} delivery as ProcessedOrder stores it, cash #{cash}, cancelled #{cancelled}" do
        expect(event({ "id" => 900 }, topic: topic))
          .to have_attributes(provider_ref: ref, cash: cash, cancelled: cancelled)
      end
    end
  end

  it "reads the same event every time it is asked" do
    order = described_class.new({ "id" => 1 }, topic: "orders/paid")
    expect(order.event).to equal(order.event)
  end

  describe ".order_id" do
    it "reads the tail of an admin_graphql_api_id given as a number" do
      expect(described_class.order_id({ "admin_graphql_api_id" => 901 })).to eq("901")
    end

    it "is the payload id as a string, else the numeric tail of its admin_graphql_api_id" do
      expect(described_class.order_id({ "id" => 900 })).to eq("900")
      expect(described_class.order_id({ "id" => 900, "admin_graphql_api_id" => "gid://shopify/Order/1" })).to eq("900")
      expect(described_class.order_id({ "id" => "", "admin_graphql_api_id" => "gid://shopify/Order/901" })).to eq("901")
    end

    it "is nil when the payload carries neither" do
      expect(described_class.order_id({ "id" => nil, "admin_graphql_api_id" => "" })).to be_nil
      expect(event({ "name" => "#1001" }).provider_ref).to be_nil
    end
  end

  describe ".cc_items" do
    let(:cc) { { "product_id" => described_class::CC_PRODUCT_ID } }

    it "keeps the line items that buy CC Money, whatever the spelling of the product id" do
      as_string = { "product_id" => described_class::CC_PRODUCT_ID.to_s }
      items = [cc, { "product_id" => 1 }, "x", nil, 5, {}, { "product_id" => "abc" }, as_string]
      expect(described_class.cc_items({ "line_items" => items }))
        .to eq([cc, as_string])
    end

    it "is empty without line items" do
      expect(described_class.cc_items({})).to eq([])
    end
  end

  describe ".parse_time" do
    it "reads a time without an offset in the app's time zone" do
      expect(described_class.parse_time("2026-11-03 09:00"))
        .to eq(Time.find_zone!("Eastern Time (US & Canada)").parse("2026-11-03 09:00"))
    end

    it "reads a time in the app's zone, and nil for a blank or impossible value" do
      expect(described_class.parse_time("2026-11-03T09:00:00-05:00"))
        .to eq(Time.zone.parse("2026-11-03 09:00:00 -05:00"))
      expect(described_class.parse_time("")).to be_nil
      expect(described_class.parse_time(nil)).to be_nil
      expect(described_class.parse_time("2026-13-45T10:00:00Z")).to be_nil
    end
  end

  describe "references" do
    it "takes a marker id only when it is the whole tag" do
      expect(references("makerepo_test_locker, locker_rental:5x, xlocker_rental:6, locker_rental:7"))
        .to eq([Payments::Reference.new(kind: "locker", record_id: 7)])
    end

    it "takes no marker id when two different ones are tagged" do
      expect(references("makerepo_test_locker, locker_rental:5, locker_rental:6"))
        .to eq([Payments::Reference.new(kind: "locker")])
    end

    it "names a membership from its marker tag" do
      expect(references("makerepo_test_membership, membership:9, makerepo_test_checkout_3"))
        .to eq([Payments::Reference.new(kind: "membership", record_id: 9, checkout_id: 3)])
    end

    it "names a membership drafted before the marker existed without a record id: its id is only in the draft's metafields" do
      expect(references("makerepo_test_membership, makerepo_test_checkout_3"))
        .to eq([Payments::Reference.new(kind: "membership", record_id: nil, checkout_id: 3)])
    end

    it "names CC Money after the tagged products" do
      hook = { "id" => 1, "tags" => "makerepo_test_locker, locker_rental:5",
               "line_items" => [{ "product_id" => described_class::CC_PRODUCT_ID }] }
      expect(event(hook).kinds).to eq(%w[locker cc_money])
    end

    it "takes the same marker id given twice as that id" do
      expect(references("makerepo_test_locker, locker_rental:7, locker_rental:7"))
        .to eq([Payments::Reference.new(kind: "locker", record_id: 7)])
    end

    it "takes the checkout id from this environment's checkout tag only" do
      expect(references("makerepo_test_job_order, job_order:4, makerepo_checkout_9, makerepo_test_checkout_3"))
        .to eq([Payments::Reference.new(kind: "job_order", record_id: 4, checkout_id: 3)])
    end

    it "names CC Money for a CC line even without any tag" do
      hook = { "id" => 1, "line_items" => [{ "product_id" => described_class::CC_PRODUCT_ID }] }
      expect(event(hook).references).to eq([Payments::Reference.new(kind: "cc_money")])
    end
  end

  describe "amount" do
    it "reads the total price with surrounding spaces, rounded to cents" do
      expect(event({ "id" => 1, "total_price" => " 12.344 " }).amount).to eq(BigDecimal("12.34"))
      expect(event({ "id" => 1, "total_price" => 7 }).amount).to eq(BigDecimal("7"))
    end

    it "is nil for a total that is not a finite number" do
      amounts = %w[Infinity -Infinity NaN 12,50].map { |total| event({ "id" => 1, "total_price" => total }).amount }
      expect(amounts).to all(be_nil)
    end
  end

  describe "paid_at" do
    let(:received) { Time.zone.parse("2026-11-04 08:00:00") }

    it "is the order's processed_at for orders/paid" do
      expect(event({ "id" => 1, "created_at" => "2026-10-30T08:00:00Z", "processed_at" => "2026-11-02T10:00:00Z" },
                   received_at: received).paid_at)
        .to eq(Time.zone.parse("2026-11-02T10:00:00Z"))
    end

    it "is when the order was received when the payload names no time" do
      expect(event({ "id" => 1 }, received_at: received).paid_at).to eq(received)
      expect(event({ "id" => 1 }, topic: "orders/fulfilled", received_at: received).paid_at).to eq(received)
    end

    it "is the time it is read when nothing else is known" do
      travel_to(Time.zone.parse("2026-11-05 10:00:00")) { expect(event({ "id" => 1 }).paid_at).to eq(Time.current) }
    end

    it "ignores processed_at for orders/fulfilled, taking the latest fulfillment" do
      hook = { "id" => 1, "processed_at" => "2026-11-01T10:00:00Z",
               "fulfillments" => [{ "created_at" => "2026-11-02T10:00:00Z" }, { "created_at" => "" }, {}, 5,
                                  { "created_at" => "2026-11-03T10:00:00Z" },
                                  { "created_at" => "2026-11-01T10:00:00Z" }] }
      expect(event(hook, topic: "orders/fulfilled").paid_at).to eq(Time.zone.parse("2026-11-03T10:00:00Z"))
    end
  end
end
