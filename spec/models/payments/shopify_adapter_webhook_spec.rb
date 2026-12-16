# frozen_string_literal: true

require "rails_helper"

# One Shopify order webhook as CustomWebhooksController hands it over (the raw body and the Rack headers): signature
# first, then the topic, then the order.
RSpec.describe Payments::ShopifyAdapter::Webhook, mutant_expression: "Payments::ShopifyAdapter*" do
  let(:secret) { "webhook-secret" }

  def hmac(body, key = secret) = Base64.strict_encode64(OpenSSL::HMAC.digest("sha256", key, body))

  def headers(body, topic: "orders/paid", key: secret)
    { "HTTP_X_SHOPIFY_TOPIC" => topic, "HTTP_X_SHOPIFY_HMAC_SHA256" => key && hmac(body, key) }
  end

  def reason
    yield
    nil
  rescue Payments::WebhookRejected => e
    e.reason
  end

  describe "#verify!" do
    let(:body) { { id: 1 }.to_json }

    it "accepts a body signed with any configured secret, skipping blank ones" do
      webhook = described_class.new(body: body, headers: headers(body, key: "old"), secrets: [nil, "", secret, "old"])
      expect(webhook.verify!).to be_nil
    end

    it "accepts a single secret given on its own" do
      expect(described_class.new(body: body, headers: headers(body), secrets: secret).verify!).to be_nil
    end

    it "refuses when no secret is configured, before reading the signature" do
      expect(reason { described_class.new(body: body, headers: {}, secrets: ["", nil]).verify! }).to eq(:not_configured)
      expect(reason { described_class.new(body: body, headers: {}, secrets: nil).verify! }).to eq(:not_configured)
    end

    it "refuses a request without the signature header" do
      bare = headers(body).except("HTTP_X_SHOPIFY_HMAC_SHA256")
      expect(reason { described_class.new(body: body, headers: bare, secrets: [secret]).verify! }).to eq(:unsigned)
    end

    it "refuses an unsigned request, and one with an empty signature" do
      expect(reason { described_class.new(body: body, headers: headers(body, key: nil), secrets: [secret]).verify! })
        .to eq(:unsigned)
      blank = headers(body).merge("HTTP_X_SHOPIFY_HMAC_SHA256" => "")
      expect(reason { described_class.new(body: body, headers: blank, secrets: [secret]).verify! }).to eq(:unsigned)
    end

    it "refuses a signature made with another secret, or over another body" do
      other = headers(body, key: "other")
      expect(reason { described_class.new(body: body, headers: other, secrets: [secret]).verify! })
        .to eq(:bad_signature)
      expect(reason { described_class.new(body: "#{body} ", headers: headers(body), secrets: [secret]).verify! })
        .to eq(:bad_signature)
    end

    it "signs the raw body as given, a nil body as the empty string" do
      expect(described_class.new(body: nil, headers: headers(""), secrets: [secret]).verify!).to be_nil
    end
  end

  describe "#event" do
    def event_for(hook, topic: "orders/paid")
      body = hook.is_a?(String) ? hook : hook.to_json
      described_class.new(body: body, headers: headers(body, topic: topic), secrets: [secret]).event
    end

    it "reads a signed order of each supported topic" do
      expect(event_for({ id: 5 }).provider_ref).to eq("5")
      expect(event_for({ id: 5 }, topic: "orders/fulfilled"))
        .to have_attributes(provider_ref: "5/fulfilled", cash: true)
      expect(event_for({ id: 5 }, topic: "orders/cancelled"))
        .to have_attributes(provider_ref: "5/cancelled", cancelled: true)
    end

    it "verifies the signature before anything else" do
      body = "not json"
      unsigned = headers(body, key: "other", topic: "orders/create")
      webhook = described_class.new(body: body, headers: unsigned, secrets: [secret])
      expect(reason { webhook.event }).to eq(:bad_signature)
    end

    it "refuses a request without the topic header" do
      body = { id: 5 }.to_json
      bare = headers(body).except("HTTP_X_SHOPIFY_TOPIC")
      expect(reason { described_class.new(body: body, headers: bare, secrets: [secret]).event })
        .to eq(:unsupported_topic)
    end

    it "refuses another topic before reading the body" do
      expect(reason { event_for("not json", topic: "orders/create") }).to eq(:unsupported_topic)
    end

    it "refuses a body that is not a JSON object, or an order without an id" do
      expect(reason { event_for("not json") }).to eq(:malformed)
      expect(reason { event_for("[1]") }).to eq(:malformed)
      expect(reason { event_for({ id: "" }) }).to eq(:malformed)
    end
  end
end
