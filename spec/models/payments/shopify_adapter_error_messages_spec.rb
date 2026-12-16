# frozen_string_literal: true

require "rails_helper"

# What Shopify answers can hold a customer's name, email and invoice URL. Every error the adapter raises, and every
# log line and error report made from one, names the status, counts and field or error-code names, never the
# answer's text.
RSpec.describe "Shopify refusals in error messages", mutant_expression: "Payments::ShopifyAdapter*" do
  let(:gid) { "gid://shopify/DraftOrder/8101" }
  let(:marker) { "customer.marker@example.test" }
  let(:logged) { [] }
  let(:reported) { [] }
  let(:draft_orders) { Payments::ShopifyAdapter::DraftOrders }

  before do
    prime_shopify_context!
    %i[error warn info].each do |level|
      allow(Rails.logger).to receive(level) { |line = nil, &block| logged << (line || block&.call).to_s }
    end
    allow(Rails.error).to receive(:report) { |error, **opts| reported << [error.message, opts.inspect] }
  end

  def answer(query, body, status: 200) = stub_shopify_graphql_body(query, body, status: status)

  def message_of(&block)
    block.call
    raise "nothing raised"
  rescue StandardError => e
    e.message
  end

  def everything_said = (logged + reported.flatten).join("\n")

  describe "draft order creation" do
    let(:create_answer) { ->(data) { answer("mutation draftOrderCreate", { "data" => data }) } }

    it "names the user error fields and count, not their messages" do
      create_answer.call({ "draftOrderCreate" => { "draftOrder" => nil, "userErrors" => [
                           { "field" => %w[input email], "message" => "#{marker} is invalid" },
                           { "field" => nil, "message" => "Invoice https://shop.example.test/i/#{marker}" }
                         ] } })
      message = message_of { draft_orders.create(variables: { input: {} }) }
      expect(message).to eq("Shopify Draft Order Creation Failed: 2 user error(s) on input.email")
    end

    it "does not print the answer when it holds no draft" do
      create_answer.call({ "draftOrderCreate" => nil, "customer" => { "email" => marker } })
      message = message_of { draft_orders.create(variables: { input: {} }) }
      expect(message).to eq("No draft order data in the answer to the draft order creation")
    end

    it "does not carry the answer of a refused status" do
      answer("mutation draftOrderCreate", { "errors" => "#{marker} unknown" }, status: 422)
      error = begin
        draft_orders.create(variables: { input: {} })
      rescue ShopifyAPI::Errors::HttpResponseError => e
        e
      end
      expect(error.message).to eq("Shopify answered HTTP 422")
      expect(error.code).to eq(422)
    end
  end

  describe "draft order lists and lookups" do
    it "names the GraphQL error codes, not their messages, when listing drafts" do
      error = { "message" => "#{marker} throttled", "extensions" => { "code" => "THROTTLED" } }
      answer("query shopifyOpenDrafts", { "errors" => [error] })
      message = message_of { draft_orders.payable_page(tag: "t", first: 1, after: nil) }
      expect(message).to eq("Shopify errors listing draft orders (THROTTLED)")
    end

    it "says no code when the errors have none" do
      answer("query shopifyOpenDrafts", { "errors" => [{ "message" => marker }] })
      message = message_of { draft_orders.payable_page(tag: "t", first: 1, after: nil) }
      expect(message).to eq("Shopify errors listing draft orders (no code)")
    end

    it "does not carry the answer of a refused status through a lookup" do
      answer("query getDraftOrder", { "errors" => marker }, status: 500)
      expect(message_of { draft_orders.fetch_result(gid) }).to eq("Shopify answered HTTP 500")
    end
  end

  describe "paid order listings" do
    def paid_page = Payments::ShopifyAdapter::PaidOrders.page(since: Date.new(2025, 9, 1))

    it "does not print the page info it could not read" do
      answer("orders(", { "data" => { "orders" => { "nodes" => [], "pageInfo" => [marker] } } })
      expect(message_of { paid_page }).to eq("Shopify gave no page info saying whether more paid orders follow (Array)")
    end

    it "names the error codes only" do
      answer("orders(", { "errors" => [{ "message" => marker, "extensions" => { "code" => "ACCESS_DENIED" } }] })
      expect(message_of { paid_page }).to eq("Shopify errors listing paid orders (ACCESS_DENIED)")
    end
  end

  describe "what a refused delete says" do
    let(:user_errors) { [{ "field" => ["id"], "message" => "Draft #{marker} cannot be deleted" }] }

    it "names the fields of the user errors in the job order refusal" do
      message = message_of { JobOrder.not_deleted_by_shopify!(user_errors) }
      expect(message).to eq("Shopify did not delete the draft order: 1 user error(s) on id")
    end

    it "keeps the bare message when Shopify gave no user errors" do
      expect(message_of { JobOrder.not_deleted_by_shopify!([]) }).to eq("Shopify did not delete the draft order")
    end
  end

  describe "the refusal sentence in the server log" do
    let(:sentence) { "Draft order is locked for #{marker}, see https://shop.example.test/admin/drafts/9?token=abc" }
    let(:user_errors) { [{ "field" => ["id"], "message" => sentence }] }

    def warned = logged.grep(/\AShopify refused/)

    it "logs a refused delete with the operation, record and draft, masking the email and the URL" do
      fake = stub_shopify_admin!
      fake.delete_user_errors = user_errors
      result = Payments::ShopifyAdapter::DraftRemoval.call(fake.draft_id, record: "LockerRental 7")
      expect(result.outcome).to eq(:open)
      expect(warned).to eq(["Shopify refused draft order delete (LockerRental 7, draft #{fake.draft_id}): " \
                            "Draft order is locked for [email], see [url]"])
      expect(everything_said).not_to include(marker, "shop.example.test")
    end

    it "keeps the sentence out of the refusal, its cause chain, the reports and the run lines" do
      fake = stub_shopify_admin!
      fake.delete_user_errors = user_errors
      error = begin
        JobOrder.not_deleted_by_shopify!(Payments::ShopifyAdapter::DraftRemoval.call(fake.draft_id).user_errors)
      rescue JobOrder::StaleDraftOrderError => e
        e
      end
      expect([error, error.cause].compact.map(&:message).join).not_to include("locked", marker)
      expect(reported.flatten.join).not_to include("locked", marker)
    end

    it "logs a refused creation with the record and masks the text, and raises without it" do
      create = { "draftOrder" => nil, "userErrors" => user_errors }
      answer("mutation draftOrderCreate", { "data" => { "draftOrderCreate" => create } })
      message = message_of { draft_orders.create(variables: { input: {} }, record: "locker 3") }
      expect(message).to eq("Shopify Draft Order Creation Failed: 1 user error(s) on id")
      expect(warned).to eq(["Shopify refused draft order creation (locker 3, draft none): " \
                            "Draft order is locked for [email], see [url]"])
    end

    it "keeps a message with line breaks on one log line" do
      message = "first\r\nFAKE line\n\n  more"
      Payments::ShopifyAdapter::RefusalLog.call(operation: "op", user_errors: [{ "message" => message }])
      expect(warned).to eq(["Shopify refused op (no record, draft none): first FAKE line more"])
    end

    it "logs one line per message and nothing when the delete succeeded" do
      fake = stub_shopify_admin!
      Payments::ShopifyAdapter::DraftRemoval.call(fake.draft_id)
      expect(warned).to be_empty
      expect(Payments::ShopifyAdapter::RefusalLog.mask("a@b.test and http://x.test/y")).to eq("[email] and [url]")
      Payments::ShopifyAdapter::RefusalLog.call(operation: "op", user_errors: [{ "message" => "one" }, "two"])
      expect(warned).to eq(["Shopify refused op (no record, draft none): one",
                            "Shopify refused op (no record, draft none): two"])
    end
  end

  describe "RefusalLog on odd input" do
    let(:log) { Payments::ShopifyAdapter::RefusalLog }

    def warned = logged.grep(/\AShopify refused/)

    it "writes nothing for no user errors and one line for a single message given bare" do
      log.call(operation: "op", user_errors: nil)
      expect(warned).to be_empty
      log.call(operation: "op", user_errors: "just one")
      expect(warned).to eq(["Shopify refused op (no record, draft none): just one"])
    end

    it "writes an empty message for an error object without one" do
      log.call(operation: "op", user_errors: [{ "field" => ["id"] }], gid: gid, record: "Membership 2")
      expect(warned).to eq(["Shopify refused op (Membership 2, draft #{gid}): "])
    end

    it "masks every address and every URL, and trims both ends of the message" do
      text = "  a@b.test c@d.test http://x.test/1 https://y.test/2  "
      expect(log.mask(text)).to eq("[email] [email] [url] [url]")
    end

    it "reads nothing and a number as text" do
      expect(log.mask(nil)).to eq("")
      expect(log.mask(42)).to eq("42")
    end
  end

  describe "a sweep whose listing Shopify refuses" do
    it "writes no answer text to the log, the run report or the error reports" do
      answer("query shopifyOpenDrafts", { "errors" => "#{marker} nope" }, status: 403)
      report = LockerRental::DraftSweep.run
      expect(everything_said).to include("listing failed")
      expect(everything_said + report.inspect).not_to include(marker)
    end
  end

  describe "the cause chain of an error from the client" do
    def chain_of(error) = [error, *(error.cause ? chain_of(error.cause) : [])]

    def raised_by
      yield
      raise "nothing raised"
    rescue StandardError => e
      e
    end

    def stub_raw(body, status:)
      stub_request(:post, shopify_graphql_url).to_return(status: status, body: body, headers: ShopifyHttpHelpers::JSON_HEADERS)
    end

    it "has no cause carrying the body of a refused status" do
      stub_raw({ "errors" => marker }.to_json, status: 422)
      error = raised_by { Payments::ShopifyAdapter.admin_client.query(query: "query x { a }") }
      expect(chain_of(error).size).to eq(1)
      expect(chain_of(error).map(&:message).join).not_to include(marker)
    end

    it "says only that the answer was not JSON" do
      stub_raw("<p>#{marker}</p>", status: 400)
      error = raised_by { Payments::ShopifyAdapter.admin_client.query(query: "query x { a }") }
      expect(error.message).to eq("Shopify sent an answer that is not JSON")
    end

    it "has no cause carrying an answer that is not JSON" do
      stub_raw("<p>#{marker}</p>", status: 400)
      error = raised_by { Payments::ShopifyAdapter.admin_client.query(query: "query x { a }") }
      expect(error).to be_a(JSON::ParserError)
      expect(chain_of(error).map(&:message).join).not_to include(marker)
      expect(chain_of(error).size).to eq(1)
    end

    it "has no cause carrying the body when a metafield lookup fails" do
      stub_raw({ "errors" => marker }.to_json, status: 500)
      error = raised_by { Payments::ShopifyAdapter::Metafields.of(gid) }
      expect(error).to be_a(Payments::ShopifyAdapter::Metafields::FAILED)
      expect(chain_of(error).map(&:message).join).not_to include(marker)
      expect(chain_of(error).size).to eq(1)
    end

    it "has no cause carrying a webhook body that is not JSON" do
      webhook = Payments::ShopifyAdapter::Webhook.new(body: "{#{marker}", headers: {}, secrets: ["s"])
      error = raised_by { webhook.send(:body) }
      expect(error).to be_a(Payments::WebhookRejected)
      expect(chain_of(error).size).to eq(1)
    end
  end
end
