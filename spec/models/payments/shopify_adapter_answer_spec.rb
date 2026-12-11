# frozen_string_literal: true

require "rails_helper"

# How every Shopify call reads one answer of the Admin GraphQL client (the client's own HttpResponse).
RSpec.describe Payments::ShopifyAdapter::Answer do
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
