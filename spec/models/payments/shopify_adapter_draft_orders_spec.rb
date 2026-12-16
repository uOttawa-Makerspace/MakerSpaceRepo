# frozen_string_literal: true

require "rails_helper"

# The gid-level draft order calls against Shopify stubbed at the HTTP boundary (WebMock): the real ShopifyAPI client
# runs, so the variables on the wire and the reading of every answer shape are pinned.
RSpec.describe Payments::ShopifyAdapter::DraftOrders, mutant_expression: "Payments::ShopifyAdapter*" do
  let(:gid) { "gid://shopify/DraftOrder/8101" }

  before { prime_shopify_context! }

  describe ".describe_user_errors" do
    it "counts every error and names each distinct field once, joining a nested field with dots" do
      errors = [{ "field" => %w[input email] }, { "field" => %w[input email] }, { "field" => nil }, "stray field text"]
      expect(described_class.describe_user_errors(errors)).to eq("4 user error(s) on input.email")
    end

    it "says no field when none names one" do
      expect(described_class.describe_user_errors([{ "field" => [] }, "text"])).to eq("2 user error(s) on no field")
    end
  end

  describe ".fetch_result" do
    def answer(body, status: 200) = stub_shopify_graphql_body("query getDraftOrder", body, status: status)

    it "is [:found, draft] for a draft, asking for it by its gid" do
      seen = answer({ "data" => { "draftOrder" => { "id" => gid, "status" => "OPEN" } } })
      expect(described_class.fetch_result(gid)).to eq([:found, { "id" => gid, "status" => "OPEN" }])
      expect(seen.map { |s| s["variables"] }).to eq([{ "id" => gid }])
    end

    it "is [:error, nil] for a 2xx answer other than 200, even one holding a draft" do
      answer({ "data" => { "draftOrder" => { "id" => gid } } }, status: 202)
      expect(described_class.fetch_result(gid)).to eq([:error, nil])
    end

    it "raises on a 200 whose body is not a JSON object, never reading it as gone or as an error" do
      stub_request(:post, shopify_graphql_url).to_return(status: 200, body: "[1]", headers: ShopifyHttpHelpers::JSON_HEADERS)
      expect { described_class.fetch_result(gid) }.to raise_error(TypeError)
    end

    it "is [:gone, nil] for a 200 with draftOrder null and no errors" do
      answer({ "data" => { "draftOrder" => nil } })
      expect(described_class.fetch_result(gid)).to eq([:gone, nil])
    end

    it "is [:error, nil] for draftOrder null beside GraphQL errors, for no draftOrder key, and for no data" do
      answer({ "data" => { "draftOrder" => nil }, "errors" => [{ "message" => "x" }] })
      expect(described_class.fetch_result(gid)).to eq([:error, nil])

      WebMock.reset!
      answer({ "data" => {} })
      expect(described_class.fetch_result(gid)).to eq([:error, nil])

      WebMock.reset!
      answer({ "data" => nil })
      expect(described_class.fetch_result(gid)).to eq([:error, nil])
    end

    it "is [:found, draft] when a draft comes with GraphQL errors" do
      answer({ "data" => { "draftOrder" => { "id" => gid } }, "errors" => [{ "message" => "partial" }] })
      expect(described_class.fetch_result(gid)).to eq([:found, { "id" => gid }])
    end
  end

  describe ".fetch_or_raise" do
    def answer(body, status: 200) = stub_shopify_graphql_body("query getDraftOrder", body, status: status)

    it "gives the found draft and the gone state" do
      seen = answer({ "data" => { "draftOrder" => { "id" => gid } } })
      expect(described_class.fetch_or_raise(gid)).to eq([:found, { "id" => gid }])
      expect(seen.map { |s| s["variables"] }).to eq([{ "id" => gid }])

      WebMock.reset!
      answer({ "data" => { "draftOrder" => nil } })
      expect(described_class.fetch_or_raise(gid)).to eq([:gone, nil])
    end

    it "raises Unanswered when Shopify does not answer the check" do
      answer({}, status: 202)
      expect { described_class.fetch_or_raise(gid) }
        .to raise_error(described_class::Unanswered, "Shopify did not answer the draft order check")
    end
  end

  describe ".create" do
    let(:variables) { { input: { note: "n", tags: ["t"] } } }

    def answer(body, status: 200) = stub_shopify_graphql_body("mutation draftOrderCreate", body, status: status)

    def created(draft, user_errors = [])
      { "data" => { "draftOrderCreate" => { "draftOrder" => draft, "userErrors" => user_errors } } }
    end

    it "sends the variables as given and gives the draft's gid and invoice URL" do
      seen = answer(created({ "id" => gid, "invoiceUrl" => "https://shop.example.test/i/1" }))
      expect(described_class.create(variables: variables)).to eq([gid, "https://shop.example.test/i/1"])
      expect(seen.map { |s| s["variables"] }).to eq([{ "input" => { "note" => "n", "tags" => ["t"] } }])
    end

    it "gives a nil invoice URL when the draft has none" do
      answer(created({ "id" => gid }))
      expect(described_class.create(variables: variables)).to eq([gid, nil])
    end

    it "raises with the status on a 2xx that is not 200" do
      answer(created({ "id" => gid }), status: 201)
      expect { described_class.create(variables: variables) }
        .to raise_error(RuntimeError, "Network error: Received HTTP 201 while creating draft order")
    end

    it "raises with the count and fields of the user errors, not their messages" do
      answer(created(nil, [{ "field" => ["input"], "message" => "bad tax" },
                           { "field" => nil, "message" => "bad line" }]))
      expect { described_class.create(variables: variables) }
        .to raise_error(RuntimeError, "Shopify Draft Order Creation Failed: 2 user error(s) on input")
    end

    it "raises on user errors even when a draft came back" do
      answer(created({ "id" => gid }, [{ "message" => "bad tax" }]))
      expect { described_class.create(variables: variables) }.to raise_error(RuntimeError, /Creation Failed: 1 user error\(s\) on no field/)
    end

    it "raises when the answer holds no draft" do
      answer({ "data" => nil })
      expect { described_class.create(variables: variables) }
        .to raise_error(RuntimeError, "No draft order data in the answer to the draft order creation")
    end
  end

  describe ".delete" do
    def answer(body, status: 200) = stub_shopify_graphql_body("mutation draftOrderDelete", body, status: status)

    def deleted(id, user_errors = [])
      { "data" => { "draftOrderDelete" => { "deletedId" => id, "userErrors" => user_errors } } }
    end

    it "is true when Shopify reports the deleted id, sending the gid as the input id" do
      seen = answer(deleted(gid))
      expect(described_class.delete(gid)).to be(true)
      expect(seen.map { |s| s["variables"] }).to eq([{ "input" => { "id" => gid } }])
    end

    it "is false without a deleted id, and hands Shopify's user errors to the caller" do
      answer(deleted("", [{ "field" => "id", "message" => "no" }]))
      errors = [{ "message" => "earlier" }]
      expect(described_class.delete(gid, user_errors_out: errors)).to be(false)
      expect(errors).to eq([{ "message" => "earlier" }, { "field" => "id", "message" => "no" }])
    end

    it "is false for an answer without data, adding no user errors" do
      answer({ "data" => nil })
      errors = []
      expect(described_class.delete(gid, user_errors_out: errors)).to be(false)
      expect(errors).to eq([])
    end

    it "raises with the status on a 2xx that is not 200" do
      answer(deleted(gid), status: 202)
      expect { described_class.delete(gid) }
        .to raise_error(RuntimeError, "Received HTTP 202 when deleting shopify draft order")
    end
  end

  describe ".payable_search" do
    it "searches the open and invoice-sent drafts carrying the tag" do
      expect(described_class.payable_search("makerepo_test_locker"))
        .to eq("(status:open OR status:invoice_sent) tag:makerepo_test_locker")
    end
  end

  describe ".payable_page" do
    let(:page) { { "nodes" => [{ "id" => gid }], "pageInfo" => { "hasNextPage" => false, "endCursor" => nil } } }

    def answer(body, status: 200) = stub_shopify_graphql_body("query shopifyOpenDrafts", body, status: status)

    it "asks for one page of the payable drafts with the tag after the cursor, and gives the draftOrders object" do
      seen = answer({ "data" => { "draftOrders" => page } })
      expect(described_class.payable_page(tag: "makerepo_test_locker", first: 25, after: "c9")).to eq(page)
      expect(seen.map { |s| s["variables"] }).to eq(
        [{ "query" => "(status:open OR status:invoice_sent) tag:makerepo_test_locker", "first" => 25, "after" => "c9" }]
      )
    end

    it "raises with the status on a 2xx that is not 200" do
      answer({ "data" => { "draftOrders" => page } }, status: 202)
      expect { described_class.payable_page(tag: "t", first: 1, after: nil) }
        .to raise_error(RuntimeError, "Received HTTP 202 when listing draft orders")
    end

    it "raises with the errors when Shopify answers with GraphQL errors" do
      answer({ "data" => { "draftOrders" => page }, "errors" => [{ "message" => "Throttled" }] })
      expect { described_class.payable_page(tag: "t", first: 1, after: nil) }
        .to raise_error(RuntimeError, "Shopify errors listing draft orders (no code)")
    end

    [
      ["no draftOrders", nil],
      ["draftOrders that is not an object", []],
      ["no nodes", { "pageInfo" => {} }],
      ["nodes that are not a list", { "nodes" => {}, "pageInfo" => {} }],
      ["no pageInfo", { "nodes" => [] }],
      ["pageInfo that is not an object", { "nodes" => [], "pageInfo" => [] }]
    ].each do |label, draft_orders|
      it "raises for #{label}" do
        answer({ "data" => { "draftOrders" => draft_orders } })
        expect { described_class.payable_page(tag: "t", first: 1, after: nil) }
          .to raise_error(RuntimeError, "No draftOrders in the answer")
      end
    end
  end

  describe ".describe_user_errors" do
    it "counts every user error and names the fields of those that are objects" do
      user_errors = ["not an object", { "field" => %w[input email] }, { "field" => nil }, { "field" => ["id"] }]

      expect(described_class.describe_user_errors(user_errors)).to eq("4 user error(s) on input.email, id")
    end

    it "says no field when none of the user errors names one" do
      expect(described_class.describe_user_errors(["not an object", {}])).to eq("2 user error(s) on no field")
    end
  end
end
