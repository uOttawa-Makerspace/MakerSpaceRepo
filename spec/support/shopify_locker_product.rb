# frozen_string_literal: true

# A product as Shopify answers Payments::ShopifyCatalog.product_query: the fields the query asks for and no others.
module ShopifyLockerProduct
  # The `media(first: 1)` part of a product or a variant; no node without a photo address.
  def shopify_media(url)
    { "nodes" => url ? [{ "preview" => { "image" => { "url" => url, "altText" => nil } } }] : [] }
  end

  def shopify_locker_variant(id, photo: nil, title: "Small", price: "10.00", sku: "S1")
    { "id" => id, "displayName" => "Lockers - #{title}", "title" => title, "price" => price, "sku" => sku,
      "media" => shopify_media(photo) }
  end

  def shopify_locker_product(gid, variants:, photo: nil)
    { "id" => gid, "title" => "Lockers", "status" => "ACTIVE", "media" => shopify_media(photo),
      "variants" => { "nodes" => variants } }
  end
end

RSpec.configure do |config|
  config.include ShopifyLockerProduct
end
