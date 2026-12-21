# frozen_string_literal: true

# Applies stored Shopify orders the way ApplyProcessedOrderJob does, without the job: the payload is stored as the
# webhook stores it (ProcessedOrder.receive!) and ShopOrderApplier applies it once. Shopify stays stubbed at the
# HTTP boundary by the examples that need a metafield lookup.
module ShopOrderApplierSpecHelpers
  # Stores `payload` under `topic`, applies it and returns the reloaded row.
  def apply_order(payload, topic: "orders/paid")
    payload = JSON.parse(payload.to_json)
    order, = ProcessedOrder.receive!(provider: "shopify", order_id: Payments::ShopifyAdapter::Order.order_id(payload),
                                     topic: topic, payload: payload, name: payload["name"])
    ShopOrderApplier.new(order).call
    order.reload
  end

  # Collects every Rails.error report as [error, context] in the returned array.
  def capture_reports
    [].tap do |reports|
      allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts[:context]] }
    end
  end

  def makerepo_field(key, value) = { namespace: "makerepo", key: key, value: value.to_s }
end
