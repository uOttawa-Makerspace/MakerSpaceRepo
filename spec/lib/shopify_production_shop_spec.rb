# frozen_string_literal: true

require "rails_helper"

# Only production and staging may talk to the production Shopify store. Every Shopify call builds its client through
# Payments::ShopifyAdapter.admin_client, which refuses the production shop in any other environment before a
# request is sent. WebMock answers every myshopify.com request, so "not requested" proves nothing left the process.
RSpec.describe "Shopify calls and the production store", :shopify_context do
  let(:production_shop) { "uottawa-makerspace" }
  let(:gid) { "gid://shopify/DraftOrder/1" }
  let(:any_shop) { %r{\Ahttps://[^/]+\.myshopify\.com/} }
  let(:gone) { { data: { draftOrder: nil } }.to_json }

  # Runs as `env`, with credentials.<env>.shopify set to `shopify` (nil: no Shopify section at all).
  def as_env(env, shopify)
    allow(Rails).to receive(:env).and_return(ActiveSupport::EnvironmentInquirer.new(env))
    creds = Rails.application.credentials
    allow(creds).to receive(:dig).and_wrap_original do |original, *keys|
      next original.call(*keys) unless keys.first(2) == [env.to_sym, :shopify]

      keys.size > 2 ? shopify&.dig(*keys.drop(2)) : shopify
    end
    allow(creds).to receive(:[]).and_wrap_original do |original, key|
      key == env.to_sym ? { shopify: shopify } : original.call(key)
    end
  end

  def shop_config(shop_name)
    ShopifyHttpHelpers::FAKE_SHOPIFY_CONFIG.merge(shop_name: shop_name)
  end

  def stub_any_shop
    stub_request(:post, any_shop).to_return(status: 200, body: gone, headers: ShopifyHttpHelpers::JSON_HEADERS)
  end

  def checkout_status = Payments::ShopifyAdapter.new.checkout_status(gid)

  %w[production staging].each do |env|
    context "in #{env}" do
      before { as_env(env, shop_config(production_shop)) }

      it "calls the production store" do
        stub = stub_request(:post, "https://uottawa-makerspace.myshopify.com/admin/api/2026-10/graphql.json")
               .to_return(status: 200, body: gone, headers: ShopifyHttpHelpers::JSON_HEADERS)
        expect(checkout_status).to eq(:gone)
        expect(stub).to have_been_requested.once
      end

      it "reads the homepage collections from the production store" do
        stub = stub_request(:post, %r{\Ahttps://uottawa-makerspace\.myshopify\.com/admin/api/})
               .with(body: /collections\(first: 8\)/)
               .to_return(status: 200, body: { data: { collections: { nodes: [{ "handle" => "kits" }] } } }.to_json,
                          headers: ShopifyHttpHelpers::JSON_HEADERS)
        expect(Payments::ShopifyCatalog.makerstore_collections).to eq([{ "handle" => "kits" }])
        expect(stub).to have_been_requested.once
      end
    end
  end

  %w[development test].each do |env|
    context "in #{env} with the production shop" do
      before { as_env(env, shop_config(production_shop)) }

      it "refuses before any request is sent" do
        stub = stub_any_shop
        expect { checkout_status }.to raise_error(ShopifyContext::ProductionShopRefused, /#{env}.*production Shopify store/)
        expect(stub).not_to have_been_requested
      end

      it "shows no homepage collections and sends nothing" do
        stub = stub_any_shop
        allow(Rails.logger).to receive(:error)
        expect(StaticPagesController.new.send(:cached_makerstore_links)).to eq([])
        expect(stub).not_to have_been_requested
        expect(Rails.logger).to have_received(:error).with(/ProductionShopRefused/)
      end
    end
  end

  context "in development" do
    it "refuses the production shop whatever its case" do
      as_env("development", shop_config("UOttawa-Makerspace"))
      stub = stub_any_shop
      expect { checkout_status }.to raise_error(ShopifyContext::ProductionShopRefused)
      expect(stub).not_to have_been_requested
    end

    it "refuses a session passed in for the production shop" do
      as_env("development", shop_config("dev-store"))
      stub = stub_any_shop
      session = ShopifyAPI::Auth::Session.new(shop: "uottawa-makerspace.myshopify.com", access_token: "shpat_test_fake")
      expect { Payments::ShopifyAdapter.admin_client(session: session) }.to raise_error(ShopifyContext::ProductionShopRefused)
      expect(stub).not_to have_been_requested
    end

    it "calls a development store" do
      as_env("development", shop_config("dev-store"))
      stub = stub_request(:post, %r{\Ahttps://dev-store\.myshopify\.com/admin/api/2026-10/graphql\.json\z})
             .to_return(status: 200, body: gone, headers: ShopifyHttpHelpers::JSON_HEADERS)
      expect(checkout_status).to eq(:gone)
      expect(stub).to have_been_requested.once
    end

    it "with no Shopify credentials says Shopify is not configured and sends nothing" do
      as_env("development", nil)
      allow(Rails.logger).to receive(:warn)
      stub = stub_any_shop
      expect { checkout_status }.to raise_error(ShopifyContext::NotConfigured, /MissingConfig/)
      expect(Payments::ShopifyCatalog.makerstore_collections).to eq([])
      expect(stub).not_to have_been_requested
    end
  end

  it "the refusal is a NotConfigured, so callers handle it as Shopify not being set up" do
    expect(ShopifyContext::ProductionShopRefused.new("development")).to be_a(ShopifyContext::NotConfigured)
  end
end
