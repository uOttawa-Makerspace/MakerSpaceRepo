# frozen_string_literal: true

module IntegrationHealth
  # Shopify: the Admin API credentials and the webhook secret are set, and the orders Shopify sends (ProcessedOrder)
  # are applied.
  #
  # Not configured: an Admin API credential is blank (Payments::ShopifyAdapter::Settings).
  # Red: the webhook secret is missing (every webhook is refused), an order failed (staff re-run it), or an order is
  # stranded (ProcessedOrder.stranded: the dispatcher or the workers are not running).
  # Amber: an order is waiting for a retry after a failed run (ProcessedOrder.retrying).
  class ShopifyOrders
    include Check

    REASONS = %i[credentials_missing webhook_secret_missing failed_orders stranded_orders retrying_orders
                 applying].freeze
    TOPICS = ["orders/paid", *ProcessedOrder::REF_SUFFIXES.keys].freeze

    def initialize(settings: Payments::ShopifyAdapter::Settings.new)
      @settings = settings
    end

    def i18n_key = :shopify

    def status
      return IntegrationHealth.off(:credentials_missing) unless @settings.credentials?
      return IntegrationHealth.failing(:webhook_secret_missing) unless @settings.webhook_secret?

      order_status
    end

    def facts
      { credentials: @settings.credentials?, api_version: @settings.api_version,
        webhook_secret: @settings.webhook_secret?, **last_received, waiting: orders.received.count,
        failed: orders.failed.count }
    end

    private

    def order_status
      return IntegrationHealth.failing(:failed_orders) if orders.failed.exists?
      return IntegrationHealth.failing(:stranded_orders) if orders.stranded.exists?
      return IntegrationHealth.warning(:retrying_orders) if orders.retrying.exists?

      IntegrationHealth.ok(:applying)
    end

    def orders = ProcessedOrder.where(provider: Payments::ShopifyAdapter::PROVIDER)

    # The time the last delivery of each topic was received, as last_orders_paid and so on.
    def last_received
      times = orders.group(:topic).maximum(:created_at)
      TOPICS.to_h { |topic| [:"last_#{topic.tr('/', '_')}", times[topic]] }
    end
  end
end
