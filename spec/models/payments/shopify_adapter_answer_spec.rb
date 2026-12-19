# frozen_string_literal: true

require "rails_helper"

# How every Shopify call reads one answer of the Admin GraphQL client (the client's own HttpResponse).
RSpec.describe Payments::ShopifyAdapter::Answer, mutant_expression: "Payments::ShopifyAdapter*" do
  def answer(body, code: 200)
    described_class.new(ShopifyAPI::Clients::HttpResponse.new(code: code, headers: {}, body: body))
  end

  describe "#ok?" do
    it "is true for HTTP 200 only, not for another 2xx" do
      expect(answer({}).ok?).to be(true)
      expect(answer({}, code: 202).ok?).to be(false)
      expect(answer({}, code: 201).ok?).to be(false)
    end
  end

  it "keeps the status and the body as the client gave them" do
    response = answer({ "data" => {} }, code: 204)
    expect([response.code, response.body]).to eq([204, { "data" => {} }])
  end

  describe "#errors?" do
    it "is true for a JSON object carrying GraphQL errors" do
      expect(answer({ "errors" => [{ "message" => "Throttled" }] }).errors?).to be(true)
    end

    it "is false for an empty or missing error list and for a body that is not a JSON object" do
      expect(answer({ "errors" => [] }).errors?).to be(false)
      expect(answer({ "data" => {} }).errors?).to be(false)
      expect(answer("errors").errors?).to be(false)
    end
  end

  describe "#error_list" do
    it "gives the errors as a list, a single error object as a list of one" do
      expect(answer({ "errors" => [{ "message" => "a" }, { "message" => "b" }] }).error_list)
        .to eq([{ "message" => "a" }, { "message" => "b" }])
      expect(answer({ "errors" => { "message" => "one" } }).error_list).to eq([{ "message" => "one" }])
    end

    it "is empty without errors and for a body that is not a JSON object" do
      expect(answer({ "data" => {} }).error_list).to eq([])
      expect(answer("errors").error_list).to eq([])
    end
  end

  describe "#error_codes" do
    def codes_of(errors) = answer({ "errors" => errors }).error_codes

    it "lists each distinct code once, in the order given" do
      errors = [{ "extensions" => { "code" => "THROTTLED" } }, { "extensions" => { "code" => "ACCESS_DENIED" } },
                { "extensions" => { "code" => "THROTTLED" } }]
      expect(codes_of(errors)).to eq("THROTTLED, ACCESS_DENIED")
    end

    it "ignores blank codes, errors without extensions and entries that are not objects" do
      errors = [{ "extensions" => { "code" => "" } }, { "message" => "m" }, "text",
                { "extensions" => { "code" => "X" } }]
      expect(codes_of(errors)).to eq("X")
    end

    it "says no code when none carries a usable one" do
      expect(codes_of([{ "extensions" => { "code" => "" } }, "text"])).to eq("no code")
      expect(answer("not an object").error_codes).to eq("no code")
    end
  end

  describe "#data" do
    let(:body) { { "data" => { "draftOrders" => { "nodes" => [1] } } } }

    it "gives all of data without a path and the value at the path with one" do
      expect(answer(body).data).to eq("draftOrders" => { "nodes" => [1] })
      expect(answer(body).data("draftOrders", "nodes")).to eq([1])
      expect(answer(body).data("orders")).to be_nil
    end

    it "is nil for a body that is not a JSON object" do
      expect(answer("data").data).to be_nil
    end
  end

  describe "#clean_data" do
    it "gives the data of an answer without GraphQL errors" do
      expect(answer({ "data" => { "node" => 1 } }).clean_data("node")).to eq(1)
      expect(answer({ "data" => { "node" => 1 } }).clean_data).to eq("node" => 1)
    end

    it "is nil when the answer carries GraphQL errors, whatever data it also holds" do
      expect(answer({ "data" => { "node" => 1 }, "errors" => [{ "message" => "x" }] }).clean_data("node")).to be_nil
    end
  end
end
