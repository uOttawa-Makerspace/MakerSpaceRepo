# frozen_string_literal: true

require "rails_helper"

RSpec.describe Payments::ShopifyAdapter::Settings do
  let(:config) { { api_key: "key", password: "token", shop_name: "dev-shop", api_version: "2025-07" } }

  it "has its credentials when every Admin API key is set, and not when one is blank or the section is empty" do
    expect(described_class.new(config:, webhook_secret: "s")).to be_credentials
    expect(described_class.new(config: config.merge(shop_name: " "), webhook_secret: "s")).not_to be_credentials
    expect(described_class.new(config: {}, webhook_secret: "s")).not_to be_credentials
  end

  it "gives the Admin API version, or nil when it is not set" do
    expect(described_class.new(config:, webhook_secret: "s").api_version).to eq("2025-07")
    expect(described_class.new(config: config.except(:api_version), webhook_secret: "s").api_version).to be_nil
  end

  it "has its webhook secret only when one is set" do
    expect(described_class.new(config:, webhook_secret: "s")).to be_webhook_secret
    expect(described_class.new(config:, webhook_secret: nil)).not_to be_webhook_secret
    expect(described_class.new(config:, webhook_secret: "")).not_to be_webhook_secret
  end

  it "reads this environment's credentials and the configured webhook secret by default" do
    allow(Rails.application.credentials).to receive(:dig).and_call_original
    allow(Rails.application.credentials).to receive(:dig).with(:test, :shopify).and_return(nil)

    settings = described_class.new
    expect(settings).not_to be_credentials
    # test and development fall back to a fixed secret (ShopifyWebhookSecret::FALLBACK)
    expect(settings).to be_webhook_secret
  end
end
