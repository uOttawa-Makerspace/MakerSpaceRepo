# frozen_string_literal: true

require "rails_helper"

# The metafield lookup against Shopify stubbed at the HTTP boundary (WebMock): the real ShopifyAPI client runs, so the
# query on the wire and the reading of every answer shape are pinned. FAILED is retried later; REJECTED is for good.
RSpec.describe Payments::ShopifyAdapter::Metafields,
               mutant_expression: ["Payments::ShopifyAdapter*", "Payments::ShopifyAdapter::Metafields*"] do
  let(:gid) { "gid://shopify/Order/31" }
  let(:failed) { ShopifyConcern::MetafieldLookupFailed }
  let(:rejected) { ShopifyConcern::MetafieldLookupRejected }
  let(:makerepo_field) { { "namespace" => "makerepo", "key" => "membership_db_reference", "value" => "7" } }

  before { prime_shopify_context! }

  def answer(body, status: 200) = stub_shopify_graphql_body("query NodeMetafields", body, status: status)

  def node_with(metafields) = { "data" => { "node" => { "metafields" => metafields } } }

  def errors(*errors) = { "errors" => errors, "data" => nil }

  def coded(code) = { "message" => "m", "extensions" => { "code" => code } }

  it "asks for the metafields of the node with the gid, and gives each metafield node" do
    seen = answer(node_with({ "edges" => [{ "node" => makerepo_field }, "x", { "node" => nil }] }))

    expect(described_class.of(gid)).to eq([makerepo_field])
    expect(seen.size).to eq(1)
    expect(seen.first["query"]).to eq(described_class::QUERY)
    expect(seen.first["variables"]).to eq("ownerId" => gid)
  end

  it "leaves out edges that are not objects or hold no node, and keeps the rest in order" do
    other = { "namespace" => "makerepo", "key" => "locker_db_reference", "value" => "4" }
    answer(node_with({ "edges" => [nil, { "node" => makerepo_field }, [1], { "cursor" => "c" }, { "node" => other }] }))

    expect(described_class.of(gid)).to eq([makerepo_field, other])
  end

  it "is [] for a blank gid without asking Shopify" do
    expect(described_class.of(nil)).to eq([])
    expect(described_class.of("")).to eq([])
    expect(a_request(:post, shopify_graphql_url)).not_to have_been_made
  end

  it "is [] for a node Shopify no longer has, and for a node of another type (no metafields)" do
    answer({ "data" => { "node" => nil } })
    expect(described_class.of(gid)).to eq([])

    WebMock.reset!
    answer({ "data" => { "node" => { "id" => gid } } })
    expect(described_class.of(gid)).to eq([])
  end

  it "fails on a 2xx answer that is not 200, naming the status" do
    answer(node_with({ "edges" => [] }), status: 202)
    expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (HTTP 202)")
  end

  it "fails, naming the error class, when the client raises for an HTTP error status" do
    answer({}, status: 500)
    expect { described_class.of(gid) }
      .to raise_error(failed, "metafield lookup failed (ShopifyAPI::Errors::HttpResponseError)")
  end

  it "fails, naming the error class, when the network times out" do
    stub_request(:post, shopify_graphql_url).to_timeout
    expect { described_class.of(gid) }.to raise_error(failed, /\Ametafield lookup failed \(Net::OpenTimeout\)\z/)
  end

  it "passes on no cause, so what the client raised does not travel with the failure" do
    answer({}, status: 500)

    expect { described_class.of(gid) }.to raise_error(failed) { |error| expect(error.cause).to be_nil }
  end

  describe "GraphQL errors" do
    it "fails (retried later) on a transient code, naming the codes once each" do
      answer(errors(coded("THROTTLED"), coded("THROTTLED")))
      expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (THROTTLED)")
    end

    it "fails when one of several codes is transient" do
      answer(errors(coded("ACCESS_DENIED"), coded("INTERNAL_SERVER_ERROR")))
      expect { described_class.of(gid) }
        .to raise_error(failed, "metafield lookup failed (ACCESS_DENIED, INTERNAL_SERVER_ERROR)")
    end

    it "fails on errors without a code" do
      answer(errors({ "message" => "boom" }, "unshaped", { "message" => "m", "extensions" => { "code" => "" } }))
      expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (GraphQL error)")
    end

    it "rejects for good on codes a retry cannot change, with the codes only" do
      answer(errors(coded("ACCESS_DENIED"), "unshaped", coded("ACCESS_DENIED"), coded("INVALID_ID")))
      expect { described_class.of(gid) }.to raise_error(rejected) { |e|
        expect(e.codes).to eq(%w[ACCESS_DENIED INVALID_ID])
        expect(e.message).to eq("metafield lookup rejected (ACCESS_DENIED, INVALID_ID)")
      }
    end

    it "is read even when the answer also holds data" do
      answer(node_with({ "edges" => [{ "node" => makerepo_field }] }).merge("errors" => [coded("THROTTLED")]))
      expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (THROTTLED)")
    end
  end

  describe "an answer that is not one to the query fails rather than reading as no metafields" do
    [
      ["no data", {}],
      ["data that is not an object", { "data" => [] }],
      ["data without the node", { "data" => {} }]
    ].each do |label, body|
      it "for #{label}" do
        answer(body)
        expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (unexpected answer)")
      end
    end

    it "for a node that is not an object" do
      answer({ "data" => { "node" => "x" } })
      expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (unexpected answer)")
    end

    it "for a node that is a list" do
      answer({ "data" => { "node" => [] } })
      expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (unexpected answer)")
    end

    [
      ["metafields that are a list", []],
      ["metafields without edges", {}],
      ["edges that are an object", { "edges" => {} }]
    ].each do |label, metafields|
      it "for #{label}" do
        answer(node_with(metafields))
        expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (unexpected answer)")
      end
    end

    it "for metafields that are not an object, or edges that are not a list" do
      answer(node_with(nil))
      expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (unexpected answer)")

      WebMock.reset!
      answer(node_with({ "edges" => nil }))
      expect { described_class.of(gid) }.to raise_error(failed, "metafield lookup failed (unexpected answer)")
    end
  end
end
