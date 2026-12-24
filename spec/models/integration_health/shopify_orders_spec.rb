# frozen_string_literal: true

require "rails_helper"

RSpec.describe IntegrationHealth::ShopifyOrders, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  before { travel_to(Time.zone.parse("2026-11-18 12:00")) }

  let(:config) { { api_key: "key", password: "token", shop_name: "dev-shop", api_version: "2025-07" } }

  def check(config: self.config, webhook_secret: "secret")
    described_class.new(settings: Payments::ShopifyAdapter::Settings.new(config:, webhook_secret:))
  end

  def order(ref, topic: "orders/paid", status: "applied", **attributes)
    ProcessedOrder.create!(provider: "shopify", provider_ref: ref, topic: topic, payload: {}, status: status,
                           **attributes)
  end

  it "is not configured while a required credential is blank" do
    expect(check(config: config.merge(password: "")).status).to eq(IntegrationHealth.off(:credentials_missing))
    expect(check(config: {}).status.level).to eq(:off)
  end

  it "fails without a webhook secret" do
    expect(check(webhook_secret: nil).status).to eq(IntegrationHealth.failing(:webhook_secret_missing))
  end

  it "fails while an order is failed" do
    order("1", status: "failed")

    expect(check.status).to eq(IntegrationHealth.failing(:failed_orders))
  end

  it "fails while an order has waited longer than the stranded limit" do
    order("1", status: "received", next_attempt_at: ProcessedOrder::STRANDED_AFTER.ago - 1.minute)

    expect(check.status).to eq(IntegrationHealth.failing(:stranded_orders))
  end

  it "needs a look while an order waits for its retry" do
    order("1", status: "received", attempts: 1, last_error: "Timeout::Error", next_attempt_at: 5.minutes.from_now)

    expect(check.status).to eq(IntegrationHealth.warning(:retrying_orders))
  end

  it "works when orders are applied, and an order waiting for or running its first attempt is normal" do
    order("1")
    order("2", status: "received", next_attempt_at: Time.current)
    order("3", status: "received", attempts: 1, leased_until: 10.minutes.from_now, next_attempt_at: Time.current)

    expect(check.status).to eq(IntegrationHealth.ok(:applying))
  end

  it "reads the settings as set or missing, and when each topic was last received" do
    order("1", created_at: 3.days.ago)
    order("1/fulfilled", topic: "orders/fulfilled", created_at: 2.days.ago)
    order("2", created_at: 1.day.ago)
    order("3", status: "failed")
    order("4", status: "received")
    ProcessedOrder.create!(provider: "other", provider_ref: "9", topic: "orders/paid", payload: {})

    expect(check.facts).to eq(credentials: true, api_version: "2025-07", webhook_secret: true,
                              last_orders_paid: Time.current, last_orders_fulfilled: 2.days.ago,
                              last_orders_cancelled: nil, waiting: 1, failed: 1)
    expect(check(config: {}, webhook_secret: "").facts).to include(credentials: false, api_version: nil,
                                                                    webhook_secret: false)
  end
end
