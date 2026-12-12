# frozen_string_literal: true

module Payments
  class ShopifyAdapter
    # The paid (and partially refunded) Shopify orders processed since a date, one page at a time, oldest first. Each order is read into the
    # payload shape of an orders/paid webhook body, with only the fields the app reads (id, admin_graphql_api_id, name,
    # processed_at, total_price, currency, tags, the customer's email, line_items with product_id, quantity and title,
    # and the order's makerepo metafields), so Order reads it as it reads a delivered one. Read only: a query, no
    # mutation.
    #
    # Shopify lists orders older than 60 days only to an app with the read_all_orders scope.
    module PaidOrders
      QUERY = <<~GRAPHQL
        query paidOrdersSince($query: String!, $first: Int!, $after: String) {
          orders(first: $first, after: $after, query: $query, sortKey: PROCESSED_AT) {
            nodes {
              id
              legacyResourceId
              name
              processedAt
              email
              tags
              currencyCode
              totalPriceSet {
                shopMoney {
                  amount
                }
              }
              lineItems(first: 20) {
                nodes {
                  title
                  quantity
                  product {
                    legacyResourceId
                  }
                }
              }
              metafields(first: 10, namespace: "makerepo") {
                nodes {
                  namespace
                  key
                  value
                }
              }
            }
            pageInfo {
              hasNextPage
              endCursor
            }
          }
        }
      GRAPHQL
      PAGE_SIZE = 10

      # `orders`: the order payloads; `next_cursor`: the cursor of the next page, nil on the last one; `wait`: the
      # seconds until Shopify's query budget covers another page of the same cost (0 when it already does or the
      # answer does not say).
      Page = Data.define(:orders, :next_cursor, :wait)

      # Each method is defined once and called on the module (module_function would add an unused private copy).
      extend self # rubocop:disable Style/ModuleFunction

      # Paid and partially refunded orders processed from the start of `since` (the app's time zone) on, in Shopify's
      # documented search form (a quoted ISO 8601 timestamp).
      def search(since)
        from = since.to_date.in_time_zone.utc.iso8601
        "(financial_status:paid OR financial_status:partially_refunded) processed_at:>='#{from}'"
      end

      # One page of the paid orders processed on or after `since` (a Date or Time), after the cursor `after` (nil: the
      # first page). Raises when Shopify does not answer with a list of orders and page info saying whether more follow.
      def page(since:, after: nil, first: PAGE_SIZE)
        answer = Answer.new(ShopifyAdapter.admin_client.query(
                              query: QUERY, variables: { query: search(since), first: first, after: after }
                            ))
        orders = listed_orders(answer)
        Page.new(orders: orders["nodes"].map { |node| payload(node) }, next_cursor: next_cursor(orders["pageInfo"]),
                 wait: wait(answer))
      end

      # The order payload of one listed order node.
      def payload(node)
        {
          "id" => node["legacyResourceId"].to_s, "admin_graphql_api_id" => node["id"], "name" => node["name"],
          "processed_at" => node["processedAt"], "total_price" => node.dig("totalPriceSet", "shopMoney", "amount"),
          "currency" => node["currencyCode"], "tags" => node["tags"], "customer" => { "email" => node["email"] },
          "line_items" => Array(node.dig("lineItems", "nodes")).map { |item| line_item(item) },
          "metafields" => Array(node.dig("metafields", "nodes"))
        }
      end

      def line_item(item)
        { "title" => item["title"], "quantity" => item["quantity"], "product_id" => item.dig("product", "legacyResourceId").to_i }
      end

      # The error codes only: an error message can quote the search.
      def listed_orders(answer)
        raise "Received HTTP #{answer.code} when listing paid orders" unless answer.ok?

        raise "Shopify errors listing paid orders (#{error_codes(answer)})" if answer.errors?

        orders = answer.data("orders")
        raise "No orders in the answer" unless orders.is_a?(Hash) && orders["nodes"].is_a?(Array)

        orders
      end

      def error_codes(answer)
        codes = answer.error_list.filter_map { |e| e.is_a?(Hash) ? e.dig("extensions", "code") : nil }.uniq
        codes.join(", ").presence || "no code"
      end

      # nil on the last page. Raises unless the page info says whether more pages follow (Shopify always sends
      # hasNextPage as true or false) and, when they do, gives a cursor: reading anything else as the last page would
      # end the listing early without a word.
      def next_cursor(info)
        more = info["hasNextPage"] if info.is_a?(Hash)
        unless [true, false].include?(more)
          raise "Shopify gave no page info saying whether more paid orders follow (#{info.inspect.truncate(80)})"
        end

        return unless more

        info["endCursor"].presence || raise("Shopify said more paid orders follow but gave no cursor")
      end

      # Shopify's cost answer: the budget refills at restoreRate points a second; the next page costs what this one
      # was estimated at.
      def wait(answer)
        cost = answer.body.dig("extensions", "cost") # a Hash body: listed_orders read it first
        throttle = cost.is_a?(Hash) ? cost["throttleStatus"] : nil
        return 0 unless throttle.is_a?(Hash) && throttle["restoreRate"].to_f.positive?

        [(cost["requestedQueryCost"].to_f - throttle["currentlyAvailable"].to_f) / throttle["restoreRate"].to_f, 0].max
      end
      private_class_method :payload, :line_item, :listed_orders, :error_codes, :next_cursor, :wait
    end
  end
end
