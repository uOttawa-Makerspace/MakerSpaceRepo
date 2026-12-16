# frozen_string_literal: true

require "rails_helper"

# How the homepage reads its two outside feeds (simpli.events workshops, Shopify store collections) through the cache,
# when the feed answers, when it cannot be reached or read, and when the code reading it fails. Stubbed at the HTTP
# boundary; the cache is a memory store so what is kept between requests is visible.
RSpec.describe "Homepage feed fetches", type: :request do
  let(:now) { Time.zone.local(2026, 3, 10, 12, 0, 0) }
  let(:simpli_url) { %r{\Ahttps://simpli\.events/api/organizer/} }
  let(:shopify_url) { %r{\Ahttps://[^/]+\.myshopify\.com/admin/api/} }
  let(:json) { { "Content-Type" => "application/json" } }
  let(:event) do
    { "name" => "Usable Workshop", "startTime" => (now + 2.days).to_i * 1000, "link" => "https://simpli.events/e/1" }
  end
  let(:node) do
    { "id" => "gid://shopify/Collection/1", "handle" => "filament", "title" => "Filament",
      "image" => { "url" => "https://cdn.example.test/filament.png" } }
  end

  around { |example| travel_to(now) { example.run } }

  before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

  def answer_events = stub_request(:get, simpli_url).to_return(status: 200, body: { events: [event] }.to_json, headers: json)

  def answer_collections
    stub_request(:post, shopify_url).with(body: /collections\(first: 8\)/)
                                    .to_return(status: 200, body: { data: { collections: { nodes: [node] } } }.to_json, headers: json)
  end

  def workshop_titles = Nokogiri::HTML(response.body).css(".workshop-card .workshop-title").map(&:text)

  def store_links = Nokogiri::HTML(response.body).css("#storeCarousel a.card").map { |a| a["href"] }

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
      "the request times out" => ->(stub) { stub.to_timeout },
      "the feed answers 500" => ->(stub) { stub.to_return(status: 500, body: "down") },
      "the feed answers with a body that is not JSON" => ->(stub) { stub.to_return(status: 200, body: "<html>down</html>") }
    }.each do |failure, answer|
      it "shows no workshops when #{failure}, and keeps showing none for the cache lifetime" do
        answer.call(stub_request(:get, simpli_url))
        get root_path
        expect(response).to have_http_status(:ok)
        expect(workshop_titles).to eq([])
        answer_events
        travel 2.minutes
        get root_path
        expect(workshop_titles).to eq([])
      end
    end

    it "shows no workshops when the code reading the feed fails" do
      answer_events
      allow(Workshop).to receive(:upcoming).and_raise(NoMethodError, "undefined method 'name'")
      get root_path
      expect(response).to have_http_status(:ok)
      expect(workshop_titles).to eq([])
    end
  end

  describe "store collections" do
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
      "the request times out" => ->(stub) { stub.to_timeout },
      "the store answers 500" => ->(stub) { stub.to_return(status: 500, body: "down") },
      "the store answers with a body that is not JSON" => ->(stub) { stub.to_return(status: 200, body: "<html>down</html>") }
    }.each do |failure, answer|
      it "shows only the store card when #{failure}, and keeps showing only it for the cache lifetime" do
        answer.call(stub_request(:post, shopify_url).with(body: /collections\(first: 8\)/))
        get root_path
        expect(response).to have_http_status(:ok)
        expect(store_links).to eq(["https://makerstore.ca"])
        answer_collections
        travel 2.minutes
        get root_path
        expect(store_links).to eq(["https://makerstore.ca"])
      end
    end

    it "shows only the store card when the code reading the collections fails" do
      answer_collections
      allow(StoreCollection).to receive(:usable).and_raise(NoMethodError, "undefined method 'title'")
      get root_path
      expect(response).to have_http_status(:ok)
      expect(store_links).to eq(["https://makerstore.ca"])
    end
  end
end
