# frozen_string_literal: true

# Shared helpers for the Shop characterization specs (chunk 8).
#
# * `block_external_http!` is a safety net: Shopify credentials ship in the test
#   config, so the network is reachable from specs. Request specs go through
#   Rack::Test, so nothing legitimate opens a socket; any attempt raises.
# * `shop_log_in!` drives the real login POST (see job_orders_request_spec).
module ShopSpecHelpers
  class NetworkBlocked < StandardError; end

  def block_external_http!
    allow_any_instance_of(Net::HTTP).to receive(:connect) do |http|
      raise NetworkBlocked, "external HTTP attempted: #{http.address}:#{http.port}"
    end
  end

  # Records every GraphQL call the ShopifyConcern makes and answers with canned
  # draft-order payloads, so no socket is ever opened.
  class FakeShopifyAdmin
    Response = Struct.new(:code, :body)
    attr_reader :calls
    attr_accessor :draft_status, :delete_user_errors, :draft_missing, :delete_returns_nothing, :missing_ids, :invoice_url, :draft_id, :fully_paid, :user_errors, :metafields, :status, :draft_statuses, :draft_pages, :fixed_cursor, :lose_delete_race, :on_query, :draft_prices, :invoice_urls

    def initialize
      @calls = []
      @invoice_url = "https://shop.example.test/invoices/abc"
      @draft_id = "gid://shopify/DraftOrder/9001"
      @fully_paid = false
      @user_errors = []
      @metafields = []
      @status = 200
      @delete_user_errors = []
      @draft_missing = false
      @delete_returns_nothing = false
      @missing_ids = []
      @draft_status = "OPEN"
      @invoice_urls = {} # draft gid => invoice URL (default @invoice_url)
      @draft_prices = {} # draft gid => unit price of its first line, remembered from draftOrderCreate
      @draft_statuses = {} # draft gid => status, for the getDraftOrder answer (default @draft_status)
      @draft_pages = [] # the draftOrders listing: one Array of { "id", "status", "tags" } nodes per page
      @created_tags = {} # draft gid => the tags draftOrderCreate sent
      @created_ids = [] # the ids of the drafts draftOrderCreate made, in order
    end

    # The tags draftOrderCreate sent for the draft `gid`.
    def created_tags(gid) = @created_tags[gid]

    attr_reader :created_ids

    # the ids passed to draftOrderDelete, in order
    def deleted_ids
      @calls.select { |c| c[:query].include?("draftOrderDelete") }.map { |c| c[:variables].dig(:input, :id) }
    end

    def query(query:, variables: nil)
      @calls << { query: query, variables: variables }
      @on_query&.call(query, variables)
      return Response.new(@status, nil) unless @status == 200

      if query.include?("paymentsOpenCheckout")
        Response.new(200, { "data" => { "draftOrders" => { "nodes" => open_checkout_nodes } } })
      elsif query.include?("shopifyOpenDrafts")
        index = variables[:after].to_s.delete_prefix("page-").then { |i| i.empty? ? 0 : i.to_i }
        more = @fixed_cursor ? true : index + 1 < @draft_pages.size
        Response.new(200, { "data" => { "draftOrders" => {
          "nodes" => @draft_pages[index] || [], "pageInfo" => { "hasNextPage" => more, "endCursor" => @fixed_cursor || "page-#{index + 1}" }
        } } })
      elsif query.include?("collections(first:")
        # The homepage store collections (Payments::ShopifyCatalog::COLLECTIONS_QUERY): none.
        Response.new(200, { "data" => { "collections" => { "nodes" => [] } } })
      elsif query.include?("NodeMetafields")
        Response.new(200, { "data" => { "node" => { "metafields" => { "edges" => @metafields.map { |m| { "node" => m } } } } } })
      elsif query.include?("draftOrderCreate")
        @draft_prices[@draft_id] = variables.dig(:input, :lineItems, 0, :originalUnitPriceWithCurrency, :amount)
        if @user_errors.empty?
          @created_tags[@draft_id] = variables.dig(:input, :tags)
          @created_ids << @draft_id
        end
        Response.new(200, { "data" => { "draftOrderCreate" => {
          "draftOrder" => (@user_errors.empty? ? { "id" => @draft_id, "invoiceUrl" => @invoice_urls.fetch(@draft_id, @invoice_url) } : nil), "userErrors" => @user_errors
        } } })
      elsif query.include?("draftOrderDelete") && @lose_delete_race
        id = variables.dig(:input, :id)
        @lose_delete_race == :paid ? @draft_statuses[id] = "COMPLETED" : @missing_ids << id
        Response.new(200, { "data" => { "draftOrderDelete" => { "deletedId" => nil, "userErrors" => [{ "field" => "id", "message" => "not deletable" }] } } })
      elsif query.include?("draftOrderDelete")
        Response.new(200, { "data" => { "draftOrderDelete" => {
          "deletedId" => (@delete_user_errors.empty? && !@delete_returns_nothing ? @draft_id : nil), "userErrors" => @delete_user_errors
        } } })
      elsif @draft_missing || @missing_ids.include?(variables&.dig(:id))
        Response.new(200, { "data" => { "draftOrder" => nil } })
      else
        price = @draft_prices[variables[:id]]
        line_items = price ? { "nodes" => [{ "originalUnitPriceSet" => { "shopMoney" => { "amount" => price } } }] } : { "nodes" => [] }
        Response.new(200, { "data" => { "draftOrder" => {
          "id" => variables[:id], "invoiceUrl" => @invoice_urls.fetch(variables[:id], @invoice_url), "status" => @draft_statuses.fetch(variables[:id], @draft_status),
          "tags" => @draft_pages.flatten.find { |n| n["id"] == variables[:id] }&.fetch("tags", nil) || [],
          "lineItems" => line_items,
          "order" => { "id" => "gid://shopify/Order/1", "fullyPaid" => @fully_paid }
        } } })
      end
    end
  end

  # The answer to the open checkout lookup: every draft made here or listed, as it stands now (the adapter checks the
  # status and the tag again, as on a real search).
  class FakeShopifyAdmin
    private

    def open_checkout_nodes
      listed = @draft_pages.flatten.to_h { |n| [n["id"], n] }
      @created_tags.each { |id, tags| listed[id] ||= { "id" => id, "status" => @draft_status, "tags" => tags } }
      listed.values.filter_map do |node|
        id = node["id"]
        next if @missing_ids.include?(id) || deleted_ids.include?(id)

        node.merge("status" => @draft_statuses.fetch(id, node["status"]), "invoiceUrl" => @invoice_urls.fetch(id, @invoice_url))
      end
    end
  end

  def stub_shopify_admin!
    fake = FakeShopifyAdmin.new
    allow(ShopifyAPI::Clients::Graphql::Admin).to receive(:new).and_return(fake)
    fake
  end

  def shop_log_in!(user, password: "asa32A353#")
    post login_authentication_path,
         params: { username_email: user.username, password: password }
    expect(response).to redirect_to(root_path)
    user
  end

  def deliveries
    ActionMailer::Base.deliveries
  end

  # Gives the user a wallet balance through a plain positive CcMoney row.
  def credit_cc!(user, amount)
    CcMoney.create!(user: user, cc: amount)
  end

  # An in-progress order owned by `user` holding one item per cc value.
  def cart_for(user, *ccs, quantity: 1)
    order = Order.create!(user: user)
    ccs.each do |cc|
      pp = create(:proficient_project, cc: cc)
      order.order_items.create!(proficient_project: pp, quantity: quantity)
    end
    order.reload
  end
end

RSpec.configure do |config|
  config.include ShopSpecHelpers, type: :request
  config.include ShopSpecHelpers, type: :model
  config.include ShopSpecHelpers, type: :system
  config.include ShopSpecHelpers, type: :job
end
