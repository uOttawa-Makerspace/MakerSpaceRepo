# frozen_string_literal: true

module Payments
  class ShopifyAdapter
    # What this environment has set up for Shopify, read from its configuration without contacting Shopify and never
    # giving a secret value: whether every Admin API credential (ShopifyContext::REQUIRED_KEYS) is set, the Admin API
    # version, and whether the webhook secret is set. The admin integrations health page shows it.
    class Settings
      # `config`: a credentials.<env>.shopify section; `webhook_secret`: the secret webhooks are verified with.
      def initialize(config: Rails.application.credentials.dig(Rails.env.to_sym, :shopify) || {},
                     webhook_secret: ShopifyApp.configuration.secret)
        @config = config
        @webhook_secret = webhook_secret
      end

      def credentials? = ShopifyContext.missing_keys(@config).none?

      def api_version = @config[:api_version].presence

      def webhook_secret? = ShopifyWebhookSecret.configured?(@webhook_secret)
    end
  end
end
