# frozen_string_literal: true

require "rails_helper"

# The paid order listing against Shopify stubbed at the HTTP boundary (WebMock): the real ShopifyAPI client runs, so
# the query and variables on the wire are asserted, and each listed order is read into the payload shape the app
# reads from an orders/paid webhook body.
RSpec.describe Payments::ShopifyAdapter::PaidOrders,
               mutant_expression: ["Payments::ShopifyAdapter*", "Payments::ShopifyAdapter::PaidOrders*"] do
  before { prime_shopify_context! }

  def node(id, **fields)
    {
      "id" => "gid://shopify/Order/#{id}", "legacyResourceId" => id.to_s, "name" => "#100#{id}",
      "processedAt" => "2025-10-02T15:00:00Z", "email" => "buyer@example.test", "tags" => ["makerepo_test_locker"],
      "currencyCode" => "CAD", "totalPriceSet" => { "shopMoney" => { "amount" => "45.0" } },
      "lineItems" => { "nodes" => [{ "title" => "Locker", "quantity" => 1, "product" => { "legacyResourceId" => "77" } },
                                   { "title" => "Custom", "quantity" => 2, "product" => nil }] },
      "metafields" => { "nodes" => [{ "namespace" => "makerepo", "key" => "locker_db_reference", "value" => "12" }] }
    }.merge(fields)
  end

  def answer(body, status: 200)
    seen = []
    stub_request(:post, shopify_graphql_url)
      .with { |req| JSON.parse(req.body)["query"].include?("query paidOrdersSince") && seen << JSON.parse(req.body) }
      .to_return(status: status, body: body.to_json, headers: ShopifyHttpHelpers::JSON_HEADERS)
    seen
  end

  def listing(nodes, has_next: false, cursor: nil, extensions: nil)
    { "data" => { "orders" => { "nodes" => nodes, "pageInfo" => { "hasNextPage" => has_next, "endCursor" => cursor } } },
      "extensions" => extensions }.compact
  end

  it "asks for one page of paid and partially refunded orders processed since the start of the date, oldest first, and sends no mutation" do
    seen = answer(listing([]))

    described_class.page(since: Date.new(2025, 9, 1), after: "c1")

    expect(seen.size).to eq(1)
    expect(seen.first["query"]).to include("orders(first: $first, after: $after, query: $query, sortKey: PROCESSED_AT)")
    expect(seen.first["query"]).not_to include("mutation")
    expect(seen.first["variables"]).to eq("query" => "(financial_status:paid OR financial_status:partially_refunded) processed_at:>='2025-09-01T04:00:00Z'", "first" => 10,
                                          "after" => "c1")
  end

  it "reads each order into the orders/paid payload fields the app reads" do
    answer(listing([node(5)]))

    payload = described_class.page(since: Date.new(2025, 9, 1)).orders.first

    expect(payload).to eq(
      "id" => "5", "admin_graphql_api_id" => "gid://shopify/Order/5", "name" => "#1005",
      "processed_at" => "2025-10-02T15:00:00Z", "total_price" => "45.0", "currency" => "CAD",
      "tags" => ["makerepo_test_locker"], "customer" => { "email" => "buyer@example.test" },
      "line_items" => [{ "title" => "Locker", "quantity" => 1, "product_id" => 77 },
                       { "title" => "Custom", "quantity" => 2, "product_id" => 0 }],
      "metafields" => [{ "namespace" => "makerepo", "key" => "locker_db_reference", "value" => "12" }]
    )
    event = Payments::ShopifyAdapter::Order.new(payload, topic: "orders/paid").event
    expect([event.kinds, event.amount, event.paid_at]).to eq([["locker"], BigDecimal("45"), Time.zone.parse("2025-10-02T15:00:00Z")])
  end

  it "gives the next cursor only while Shopify says another page follows" do
    answer(listing([node(1)], has_next: true, cursor: "abc"))
    expect(described_class.page(since: Date.new(2025, 9, 1)).next_cursor).to eq("abc")

    WebMock.reset!
    answer(listing([node(1)], has_next: false, cursor: "abc"))
    expect(described_class.page(since: Date.new(2025, 9, 1)).next_cursor).to be_nil
  end

  it "raises when Shopify says more orders follow but gives no cursor, rather than ending the listing early" do
    answer(listing([node(1)], has_next: true, cursor: nil))

    expect { described_class.page(since: Date.new(2025, 9, 1)) }
      .to raise_error(RuntimeError, "Shopify said more paid orders follow but gave no cursor")
  end

  it "says how long to wait until the query budget covers the next page" do
    short = { "cost" => { "requestedQueryCost" => 300, "throttleStatus" => { "currentlyAvailable" => 100, "restoreRate" => 50 } } }
    answer(listing([], extensions: short))
    expect(described_class.page(since: Date.new(2025, 9, 1)).wait).to eq(4.0)

    WebMock.reset!
    plenty = { "cost" => { "requestedQueryCost" => 300, "throttleStatus" => { "currentlyAvailable" => 900, "restoreRate" => 50 } } }
    answer(listing([], extensions: plenty))
    expect(described_class.page(since: Date.new(2025, 9, 1)).wait).to eq(0)

    WebMock.reset!
    answer(listing([]))
    expect(described_class.page(since: Date.new(2025, 9, 1)).wait).to eq(0)
  end

  it "raises with the error codes only when Shopify answers with GraphQL errors" do
    answer({ "errors" => [{ "message" => "Throttled for query financial_status:paid", "extensions" => { "code" => "THROTTLED" } }] })

    expect { described_class.page(since: Date.new(2025, 9, 1)) }
      .to raise_error(RuntimeError, "Shopify errors listing paid orders (THROTTLED)")
  end

  it "raises on errors without a code, an answer without orders, and a 2xx that is not 200" do
    answer({ "errors" => [{ "message" => "boom" }, "unshaped"] })
    expect { described_class.page(since: Date.new(2025, 9, 1)) }.to raise_error(RuntimeError, /\(no code\)/)

    WebMock.reset!
    answer({ "data" => { "orders" => nil } })
    expect { described_class.page(since: Date.new(2025, 9, 1)) }.to raise_error(RuntimeError, "No orders in the answer")

    WebMock.reset!
    answer({}, status: 202)
    expect { described_class.page(since: Date.new(2025, 9, 1)) }.to raise_error(RuntimeError, /HTTP 202/)
  end

  it "starts the search at the start of the day of a time given late in the day, and sends the page size asked for" do
    seen = answer(listing([]))
    described_class.page(since: Time.zone.parse("2025-09-01 22:30"), first: 3)
    expect(seen.first["variables"]).to include("first" => 3, "after" => nil)
    expect(seen.first["variables"]["query"]).to end_with("processed_at:>='2025-09-01T04:00:00Z'")
  end

  it "reads an order without line items or metafields as empty lists, and a numeric id as a string" do
    answer(listing([node(6).merge("legacyResourceId" => 6).except("lineItems", "metafields")]))
    payload = described_class.page(since: Date.new(2025, 9, 1)).orders.first
    expect(payload.values_at("id", "line_items", "metafields")).to eq(["6", [], []])
  end

  it "gives no next cursor when Shopify says no page follows, with or without a cursor" do
    answer(listing([], has_next: false, cursor: nil))
    expect(described_class.page(since: Date.new(2025, 9, 1)).next_cursor).to be_nil
  end

  # Shopify always sends pageInfo with hasNextPage true or false when the query asks for it. Anything else would end
  # the listing early without a word, so it raises like the other malformed answers.
  it "raises when the page info is missing, null, not an object, or does not say whether a page follows" do
    [nil, [], [{ "hasNextPage" => true, "endCursor" => "abc" }], 1, "abc", {}, { "hasNextPage" => nil },
     { "hasNextPage" => "true", "endCursor" => "abc" }].each do |info|
      WebMock.reset!
      answer({ "data" => { "orders" => { "nodes" => [node(1)], "pageInfo" => info } } })
      expect { described_class.page(since: Date.new(2025, 9, 1)) }
        .to raise_error(RuntimeError, "Shopify gave no page info saying whether more paid orders follow (#{info.class})"),
            info.inspect
    end

    WebMock.reset!
    answer({ "data" => { "orders" => { "nodes" => [] } } })
    expect { described_class.page(since: Date.new(2025, 9, 1)) }
      .to raise_error(RuntimeError, "Shopify gave no page info saying whether more paid orders follow (NilClass)")
  end

  it "raises when Shopify says more orders follow but the page info has no cursor" do
    answer({ "data" => { "orders" => { "nodes" => [], "pageInfo" => { "hasNextPage" => true } } } })
    expect { described_class.page(since: Date.new(2025, 9, 1)) }
      .to raise_error(RuntimeError, "Shopify said more paid orders follow but gave no cursor")
  end

  it "raises when Shopify says more orders follow but gives an empty cursor" do
    answer(listing([], has_next: true, cursor: ""))
    expect { described_class.page(since: Date.new(2025, 9, 1)) }
      .to raise_error(RuntimeError, "Shopify said more paid orders follow but gave no cursor")
  end

  it "reads fractional costs and refill rates" do
    throttle = { "currentlyAvailable" => 100.5, "restoreRate" => 50.0 }
    cost = { "cost" => { "requestedQueryCost" => 300, "throttleStatus" => throttle } }
    answer(listing([], extensions: cost))
    expect(described_class.page(since: Date.new(2025, 9, 1)).wait).to eq(3.99)
  end

  it "reads a fractional query cost and a refill rate below one point a second" do
    throttle = { "currentlyAvailable" => 0.25, "restoreRate" => 0.5 }
    answer(listing([], extensions: { "cost" => { "requestedQueryCost" => 10.5, "throttleStatus" => throttle } }))
    expect(described_class.page(since: Date.new(2025, 9, 1)).wait).to eq(20.5)
  end

  it "does not wait when the answer gives no refill rate, a zero one, or no throttle status" do
    [{ "cost" => { "requestedQueryCost" => 300,
                   "throttleStatus" => { "currentlyAvailable" => 0, "restoreRate" => 0 } } },
     { "cost" => { "requestedQueryCost" => 300, "throttleStatus" => { "currentlyAvailable" => 0 } } },
     { "cost" => { "requestedQueryCost" => 300 } },
     { "cost" => { "requestedQueryCost" => 300, "throttleStatus" => 5 } },
     { "cost" => 5 }].each do |extensions|
      WebMock.reset!
      answer(listing([], extensions: extensions))
      expect(described_class.page(since: Date.new(2025, 9, 1)).wait).to eq(0), extensions.inspect
    end
  end

  it "names each error code once, in order, and leaves out errors that are not objects" do
    coded = ->(code) { { "extensions" => { "code" => code } } }
    answer({ "errors" => [coded.call("THROTTLED"), "unshaped", coded.call("MAX_COST_EXCEEDED"),
                          coded.call("THROTTLED")] })
    expect { described_class.page(since: Date.new(2025, 9, 1)) }
      .to raise_error(RuntimeError, "Shopify errors listing paid orders (THROTTLED, MAX_COST_EXCEEDED)")
  end

  it "raises on an answer whose orders are not an object or whose nodes are not a list" do
    [{ "orders" => [] }, { "orders" => {} }, { "orders" => { "nodes" => {} } }, nil].each do |data|
      WebMock.reset!
      answer({ "data" => data })
      expect { described_class.page(since: Date.new(2025, 9, 1)) }
        .to raise_error(RuntimeError, "No orders in the answer"), data.inspect
    end
  end

  it "reads a cost and refill rate that arrive as numeric strings" do
    throttle = { "currentlyAvailable" => "100", "restoreRate" => "50" }
    answer(listing([], extensions: { "cost" => { "requestedQueryCost" => "300", "throttleStatus" => throttle } }))
    expect(described_class.page(since: Date.new(2025, 9, 1)).wait).to eq(4.0)
  end

  it "reads a missing query cost or a missing available budget as zero" do
    throttle = { "currentlyAvailable" => 100, "restoreRate" => 50 }
    answer(listing([], extensions: { "cost" => { "throttleStatus" => throttle } }))
    expect(described_class.page(since: Date.new(2025, 9, 1)).wait).to eq(0)

    WebMock.reset!
    cost = { "requestedQueryCost" => 300, "throttleStatus" => { "restoreRate" => 50 } }
    answer(listing([], extensions: { "cost" => cost }))
    expect(described_class.page(since: Date.new(2025, 9, 1)).wait).to eq(6.0)
  end

  it "reads a line item without a title or a quantity as nil in both" do
    answer(listing([node(5, "lineItems" => { "nodes" => [{ "product" => nil }] })]))
    item = described_class.page(since: Date.new(2025, 9, 1)).orders.first["line_items"]
    expect(item).to eq([{ "title" => nil, "quantity" => nil, "product_id" => 0 }])
  end
end
