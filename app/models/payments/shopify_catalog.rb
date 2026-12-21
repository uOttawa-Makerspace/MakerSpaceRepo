# frozen_string_literal: true

module Payments
  # Reads of the Shopify store's catalogue (a product, the homepage collections). Not payments, but Shopify: it sits
  # beside Payments::ShopifyAdapter so nothing outside app/models/payments/ talks to the Shopify SDK.
  module ShopifyCatalog
    COLLECTIONS_QUERY = <<~QUERY
      query {
        collections(first: 8) {
          nodes {
            id
            handle
            description
            title
            image {
              url
            }
          }
        }
      }
    QUERY

    # What the request for the homepage collections raises when the store, not this code, fails, beside the network
    # errors (FeedItems.request): an answer the client refuses (HttpResponseError, with MaxHttpRetriesExceededError
    # under it), a redirect answer HTTParty refuses to follow (HTTParty::ResponseError: RedirectionTooDeep on a loop,
    # DuplicateLocationHeader) and ShopifyContext::NotConfigured (the production store refused outside production).
    REQUEST_FAILURES = [ShopifyAPI::Errors::HttpResponseError, HTTParty::ResponseError,
                        ShopifyContext::NotConfigured].freeze

    module_function

    # The product `gid` (gid://shopify/Product/...) with its first media and its first 25 variants; nil when Shopify
    # has no such product. Raises when Shopify does not answer.
    def product(gid)
      response = ShopifyAdapter.admin_client.query(query: product_query(gid))
      response.body['data']['product']
    end

    # NOTE: This gets first 25 variants, if there's more (for some reason) you'll need to bump this up.
    def product_query(gid)
      <<~QUERY
        query {
          product(id: "#{gid}") {
            id
            title
            status
            media(first: 1) {
              nodes {
                preview {
                  image {
                    url
                    altText
                  }
                }
              }
            }
            variants(first: 25) {
              nodes {
                id
                displayName
                title
                price
                sku
                media(first: 1) {
                  nodes {
                    preview {
                      image {
                        url
                        altText
                      }
                    }
                  }
                }
              }
            }
          }
        }
      QUERY
    end

    # The first 8 collections of the configured store ({ "id", "handle", "description", "title", "image" } nodes),
    # read with only its shop_name and access token, so it needs no credentials api_key or api_version.
    # ensure_setup! only primes Context.api_version for the client; it never raises and its result is ignored, so an
    # incomplete config behaves as it always did (boot priming, or the client's default). [] without a token or a
    # shop_name; nil when the answer has no collection nodes. Raises FeedItems::Unreadable when the request fails
    # (network, REQUEST_FAILURES; outside production, the production store is refused) or the answer is not a 200 (the
    # client passes a 202 or 204 through), and JSON::ParserError for a body that is not JSON.
    def makerstore_collections
      session = makerstore_session
      return [] unless session

      ShopifyContext.ensure_setup!
      answer = FeedItems.request(*REQUEST_FAILURES) do
        ShopifyAdapter::Answer.new(ShopifyAdapter.admin_client(session: session).query(query: COLLECTIONS_QUERY))
      end
      raise FeedItems::Unreadable, "HTTP #{answer.code}" unless answer.ok?

      answer.data("collections", "nodes")
    end

    # A session for the configured shop with only its access token; nil without either.
    def makerstore_session
      shopify = Rails.application.credentials.dig(Rails.env.to_sym, :shopify) || {}
      return if shopify[:password].blank? || shopify[:shop_name].blank?

      # to_s: sorbet type-checks access_token as String, and a YAML token of only digits parses as an Integer.
      ShopifyAPI::Auth::Session.new(shop: "#{shopify[:shop_name]}.myshopify.com", access_token: shopify[:password].to_s)
    end
  end
end
