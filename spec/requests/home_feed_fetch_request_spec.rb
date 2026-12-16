# frozen_string_literal: true

require "rails_helper"

# How the homepage reads its two outside feeds (simpli.events workshops, Shopify store collections) through the cache,
# when the feed answers, when it cannot be reached or read, and when the code reading it fails. Stubbed at the HTTP
# boundary; the cache is a memory store so what is kept between requests is visible. A feed that fails is reported
# once, shown as empty, and asked again after a minute; a failure of the code reading it raises.
RSpec.describe "Homepage feed fetches", type: :request,
  mutant_expression: ["FeedItems*", "StoreCollection*", "Workshop*", "StaticPagesController#cached_feed",
                       "StaticPagesController#cached_workshops", "StaticPagesController#cached_makerstore_links",
                       "StaticPagesController#fetch_simpli_events", "StaticPagesController#simpli_events_response",
                       "StaticPagesController#home_makerstore_links", "Payments::ShopifyCatalog#makerstore_collections",
                       "Payments::ShopifyCatalog#makerstore_session"] do
  let(:now) { Time.zone.local(2026, 3, 10, 12, 0, 0) }
  let(:simpli_url) { %r{\Ahttps://simpli\.events/api/organizer/} }
  let(:shopify_url) { %r{\Ahttps://[^/]+\.myshopify\.com/admin/api/} }
  let(:event) do
    { "name" => "Usable Workshop", "startTime" => (now + 2.days).to_i * 1000, "link" => "https://simpli.events/e/1" }
  end
  let(:node) do
    { "id" => "gid://shopify/Collection/1", "handle" => "filament", "title" => "Filament",
      "image" => { "url" => "https://cdn.example.test/filament.png" } }
  end

  around { |example| travel_to(now) { example.run } }

  before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

  def json = { "Content-Type" => "application/json" }

  def answer_events
    stub_request(:get, simpli_url).to_return(status: 200, body: { events: [event] }.to_json, headers: json)
  end

  def answer_collections
    body = { data: { collections: { nodes: [node] } } }.to_json
    stub_request(:post, shopify_url).with(body: /collections\(first: 8\)/)
                                    .to_return(status: 200, body: body, headers: json)
  end

  def workshop_titles = Nokogiri::HTML(response.body).css(".workshop-card .workshop-title").map(&:text)

  def store_links = Nokogiri::HTML(response.body).css("#storeCarousel a.card").map { |a| a["href"] }

  # The request with application errors raised to the example (Rails 8.1 otherwise renders them as a 500 page).
  def get_raising_app_errors(path)
    env_config = Rails.application.env_config
    previous = env_config["action_dispatch.show_exceptions"]
    env_config["action_dispatch.show_exceptions"] = :none
    get(path)
  ensure
    env_config["action_dispatch.show_exceptions"] = previous
  end

  def capture_reports
    reports = []
    allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
    reports
  end

  # The one report of a feed that could not be read: a handled warning naming the feed and the error class only.
  def expect_one_unreadable_report(reports, feed, detail)
    expect(reports.map { |error, _| [error.class, error.message] })
      .to eq([[FeedItems::Unreadable, "#{feed} could not be read: #{detail}"]])
    expect(reports.first.last).to include(handled: true, severity: :warning, context: include(feed: feed))
    expect(reports.inspect).not_to include("down<")
  end

  describe "workshops" do
    it "shows the feed's workshops and asks the feed once while they are cached" do
      feed = answer_events
      get root_path
      expect(workshop_titles).to eq(["Usable Workshop"])
      travel 14.minutes
      get root_path
      expect(workshop_titles).to eq(["Usable Workshop"])
      expect(feed).to have_been_requested.once
    end

    {
      "the request times out" => [->(stub) { stub.to_timeout }, "Net::OpenTimeout"],
      "the connection is refused" => [->(stub) { stub.to_raise(Errno::ECONNREFUSED) }, "Errno::ECONNREFUSED"],
      "the network is down" => [->(stub) { stub.to_raise(Errno::ENETDOWN) }, "Errno::ENETDOWN"],
      "the compressed body cannot be inflated" => [->(stub) { stub.to_raise(Zlib::DataError) }, "Zlib::DataError"],
      "the feed answers 500" => [->(stub) { stub.to_return(status: 500, body: "<p>down</p>") }, "HTTP 500"],
      "the feed answers with a body that is not JSON" =>
        [->(stub) { stub.to_return(status: 200, body: "<html>down</html>") }, "JSON::ParserError"],
      "the feed answers 204 with no body" => [->(stub) { stub.to_return(status: 204, body: "") }, "JSON::ParserError"],
      "the answer is a list, not an object" =>
        [->(stub) { stub.to_return(status: 200, body: ["down<"].to_json) }, "the answer is not an object"],
      "the answer has no events" =>
        [->(stub) { stub.to_return(status: 200, body: { error: "down<" }.to_json) }, "events is not a list"]
    }.each do |failure, (answer, detail)|
      it "shows no workshops when #{failure}, reports it once, and asks the feed again after a minute" do
        reports = capture_reports
        failing = answer.call(stub_request(:get, simpli_url))
        get root_path
        expect(response).to have_http_status(:ok)
        expect(workshop_titles).to eq([])
        travel 50.seconds
        get root_path
        expect(workshop_titles).to eq([])
        expect(failing).to have_been_requested.once
        expect_one_unreadable_report(reports, "SimpliEvents", detail)
        answer_events
        travel 20.seconds
        get root_path
        expect(workshop_titles).to eq(["Usable Workshop"])
      end
    end

    it "raises (a 500 page) rather than showing no workshops when the code reading the feed fails" do
      answer_events
      allow(Workshop).to receive(:upcoming).and_raise(NoMethodError, "undefined method 'name'")
      get root_path
      expect(response).to have_http_status(:internal_server_error)
      expect { get_raising_app_errors(root_path) }.to raise_error(NoMethodError)
    end

    it "raises when the reading code, not the request, raises an error of a network kind" do
      answer_events
      allow(Workshop).to receive(:upcoming).and_raise(IOError, "closed stream")
      expect { get_raising_app_errors(root_path) }.to raise_error(IOError)
    end
  end

  describe "store collections" do
    json = { "Content-Type" => "application/json" }

    it "shows the store's collections and asks the store once while they are cached" do
      store = answer_collections
      get root_path
      expect(store_links).to eq(["https://makerstore.ca/collections/filament", "https://makerstore.ca"])
      travel 59.minutes
      get root_path
      expect(store_links).to eq(["https://makerstore.ca/collections/filament", "https://makerstore.ca"])
      expect(store).to have_been_requested.once
    end

    {
      "the request times out" => [->(stub) { stub.to_timeout }, "Net::OpenTimeout"],
      "the network is down" => [->(stub) { stub.to_raise(Errno::ENETDOWN) }, "Errno::ENETDOWN"],
      "the compressed body cannot be inflated" => [->(stub) { stub.to_raise(Zlib::DataError) }, "Zlib::DataError"],
      "the store redirects in a loop" =>
        [->(stub) { stub.to_raise(HTTParty::RedirectionTooDeep) }, "HTTParty::RedirectionTooDeep"],
      "the store answers 500" =>
        [->(stub) { stub.to_return(status: 500, body: "<p>down</p>") }, "ShopifyAPI::Errors::HttpResponseError"],
      "the store answers 401" => [->(stub) {
 stub.to_return(status: 401, body: { errors: "down<" }.to_json, headers: json) },
                                  "ShopifyAPI::Errors::HttpResponseError"],
      "the store answers with a body that is not JSON" =>
        [->(stub) { stub.to_return(status: 200, body: "<html>down</html>") }, "JSON::ParserError"],
      "the store answers 202" =>
        [->(stub) {
 stub.to_return(status: 202, body: { data: { collections: { nodes: [] } } }.to_json, headers: json) },
         "HTTP 202"],
      "the answer has no collections" =>
        [->(stub) { stub.to_return(status: 200, body: { data: nil, errors: ["down<"] }.to_json, headers: json) },
         "collections is not a list"]
    }.each do |failure, (answer, detail)|
      it "shows only the store card when #{failure}, reports it once, and asks the store again after a minute" do
        reports = capture_reports
        failing = answer.call(stub_request(:post, shopify_url).with(body: /collections\(first: 8\)/))
        get root_path
        expect(response).to have_http_status(:ok)
        expect(store_links).to eq(["https://makerstore.ca"])
        travel 50.seconds
        get root_path
        expect(store_links).to eq(["https://makerstore.ca"])
        expect(failing).to have_been_requested.once
        expect_one_unreadable_report(reports, "Shopify collections", detail)
        answer_collections
        travel 20.seconds
        get root_path
        expect(store_links).to eq(["https://makerstore.ca/collections/filament", "https://makerstore.ca"])
      end
    end

    it "raises (a 500 page) rather than showing only the store card when the code reading the collections fails" do
      answer_collections
      allow(StoreCollection).to receive(:usable).and_raise(NoMethodError, "undefined method 'title'")
      get root_path
      expect(response).to have_http_status(:internal_server_error)
      expect { get_raising_app_errors(root_path) }.to raise_error(NoMethodError)
    end

    it "raises when the reading code, not the request, raises an error of a network kind" do
      answer_collections
      allow(StoreCollection).to receive(:usable).and_raise(Errno::ENOENT)
      expect { get_raising_app_errors(root_path) }.to raise_error(Errno::ENOENT)
    end
  end
end
