# frozen_string_literal: true

require "rails_helper"

# The homepage lists items from two outside feeds: upcoming workshops (simpli.events) and store collections
# (Shopify). These examples send items the page cannot use beside a usable one, at the HTTP boundary.
RSpec.describe "Homepage feed items", type: :request,
  mutant_expression: ["FeedItems*", "StoreCollection*", "Workshop*", "StaticPagesController#cached_feed",
                       "StaticPagesController#cached_workshops", "StaticPagesController#cached_makerstore_links",
                       "StaticPagesController#fetch_simpli_events", "StaticPagesController#simpli_events_response",
                       "StaticPagesController#home_makerstore_links", "Payments::ShopifyCatalog#makerstore_collections",
                       "Payments::ShopifyCatalog#makerstore_session"] do
  let(:now) { Time.zone.local(2026, 3, 10, 12, 0, 0) }
  let(:usable_event) do
    { "name" => "Usable Workshop", "startTime" => (now + 2.days).to_i * 1000, "link" => "https://simpli.events/e/1" }
  end
  let(:usable_node) do
    { "id" => "gid://shopify/Collection/1", "handle" => "filament", "title" => "Filament",
      "image" => { "url" => "https://cdn.example.test/filament.png" } }
  end

  around { |example| travel_to(now) { example.run } }

  def stub_events(*events)
    stub_request(:get, %r{\Ahttps://simpli\.events/api/organizer/})
      .to_return(status: 200, body: { events: events }.to_json, headers: { "Content-Type" => "application/json" })
  end

  def stub_collections(*nodes) = stub_collection_nodes(nodes)

  def stub_collection_nodes(nodes)
    stub_request(:post, %r{\Ahttps://[^/]+\.myshopify\.com/admin/api/})
      .with(body: /collections\(first: 8\)/)
      .to_return(status: 200, body: { data: { collections: { nodes: nodes } } }.to_json,
                 headers: { "Content-Type" => "application/json" })
  end

  def store_links = store_cards.map(&:first)

  def store_card_only = ["https://makerstore.ca", "MakerStore"]

  def workshop_titles
    Nokogiri::HTML(response.body).css(".workshop-card .workshop-title").map(&:text)
  end

  def store_cards
    Nokogiri::HTML(response.body).css("#storeCarousel a.card").map { |a| [a["href"], a.at_css(".card-title").text] }
  end

  describe "workshops" do
    it "shows a usable workshop with its day, month and start time" do
      stub_events(usable_event)
      get root_path
      expect(response).to have_http_status(:ok)
      card = Nokogiri::HTML(response.body).at_css(".workshop-card")
      expect(card.at_css(".workshop-title").text).to eq("Usable Workshop")
      expect(card.at_css(".workshop-date").text.squish).to eq("12 Mar")
      expect(card.at_css(".workshop-date-side").text.squish).to eq("Thu, Mar 12, 12:00 PM")
    end

    it "shows a workshop whose start time is a whole number written as a decimal" do
      stub_events(usable_event.merge("startTime" => usable_event["startTime"].to_f))
      get root_path
      expect(workshop_titles).to eq(["Usable Workshop"])
    end

    {
      "has no startTime" => { "name" => "Odd" },
      "has a null startTime" => { "name" => "Odd", "startTime" => nil },
      "has a startTime that is not a number" => { "name" => "Odd", "startTime" => "next tuesday" },
      "has a startTime written as a string of digits" => { "name" => "Odd", "startTime" => "1773403200000" }
    }.each do |shape, event|
      it "leaves out an event that #{shape}, never showing it at a made-up time, and keeps the others" do
        stub_events(usable_event, event)
        allow(Rails.logger).to receive(:warn)
        get root_path
        expect(response).to have_http_status(:ok)
        expect(workshop_titles).to eq(["Usable Workshop"])
        expect(Rails.logger).to have_received(:warn)
          .with("Workshop events: 1 items left out (start_time_unreadable: 1)")
      end
    end

    it "leaves out an event whose startTime is too large to be a number of milliseconds and keeps the others" do
      body = %({"events": [#{usable_event.to_json}, {"name": "Odd", "startTime": 1e400}]})
      stub_request(:get, %r{\Ahttps://simpli\.events/api/organizer/})
        .to_return(status: 200, body: body, headers: { "Content-Type" => "application/json" })
      allow(Rails.logger).to receive(:warn)
      get root_path
      expect(response).to have_http_status(:ok)
      expect(workshop_titles).to eq(["Usable Workshop"])
      expect(Rails.logger).to have_received(:warn)
        .with("Workshop events: 1 items left out (start_time_unreadable: 1)")
    end

    it "leaves out an event that is not an object and keeps the others" do
      stub_events(usable_event, "Odd")
      get root_path
      expect(response).to have_http_status(:ok)
      expect(workshop_titles).to eq(["Usable Workshop"])
    end

    it "reports the left-out events as one handled warning, counted by reason" do
      reports = []
      allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
      stub_events(usable_event, { "name" => "Odd" }, "Odd", { "name" => "Odd", "startTime" => "soon" })
      get root_path
      expect(reports.size).to eq(1)
      error, opts = reports.first
      expect(error).to be_a(FeedItems::Problem)
      expect(error.message).to eq("Workshop events: 3 items left out")
      context = { feed: "Workshop events", left_out: { start_time_unreadable: 2, not_an_object: 1 } }
      expect(opts).to include(handled: true, severity: :warning, context: context)
    end

    it "does not count a past event as left out" do
      allow(Rails.error).to receive(:report)
      stub_events(usable_event, usable_event.merge("name" => "Past", "startTime" => (now - 1.day).to_i * 1000))
      get root_path
      expect(workshop_titles).to eq(["Usable Workshop"])
      expect(Rails.error).not_to have_received(:report)
    end

    it "shows an event that starts this second and leaves out one that started a second ago" do
      stub_events(usable_event.merge("name" => "Now", "startTime" => now.to_i * 1000),
                  usable_event.merge("name" => "Just started", "startTime" => (now.to_i * 1000) - 1))
      get root_path
      expect(workshop_titles).to eq(["Now"])
    end
  end

  describe "store collections" do
    it "shows a usable collection as a card linking to the store" do
      stub_collections(usable_node)
      get root_path
      expect(store_cards).to eq([["https://makerstore.ca/collections/filament", "Filament"], store_card_only])
    end

    {
      "has no image" => { "image" => nil },
      "has an image without a URL" => { "image" => {} },
      "has an image URL that is not absolute" => { "image" => { "url" => "resin.png" } },
      "has an image URL that cannot be parsed" => { "image" => { "url" => "https://cdn example test/resin.png" } },
      "has a javascript: image URL" => { "image" => { "url" => "javascript:alert(1)" } },
      "has a data: image URL" => { "image" => { "url" => "data:image/png;base64,iVBORw0KGgo=" } },
      "has a file: image URL" => { "image" => { "url" => "file:///etc/resin.png" } },
      "has an http image URL without a host" => { "image" => { "url" => "https:/resin.png" } },
      "has no handle" => { "handle" => nil },
      "has no title" => { "title" => nil },
      "has a blank title" => { "title" => "  " }
    }.each do |shape, change|
      it "leaves out a collection that #{shape} and keeps the others, with a warning" do
        stub_collections(usable_node.merge("handle" => "resin", "title" => "Resin").merge(change), usable_node)
        allow(Rails.logger).to receive(:warn)
        get root_path
        expect(response).to have_http_status(:ok)
        expect(store_cards).to eq([["https://makerstore.ca/collections/filament", "Filament"], store_card_only])
        expect(Rails.logger).to have_received(:warn)
          .with(/\AShopify collections: 1 items left out \(\w+_missing: 1\)\z/)
      end
    end

    it "leaves out a node that is not an object and keeps the others" do
      stub_collections(usable_node, "Odd")
      get root_path
      expect(response).to have_http_status(:ok)
      expect(store_links).to eq(["https://makerstore.ca/collections/filament", "https://makerstore.ca"])
    end

    it "reports the left-out collections as one handled warning, counted by reason" do
      reports = []
      allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
      stub_collections(usable_node.merge("image" => nil), usable_node.merge("title" => nil), "Odd",
                       usable_node)
      get root_path
      expect(reports.size).to eq(1)
      error, opts = reports.first
      expect(error).to be_a(FeedItems::Problem)
      expect(error.message).to eq("Shopify collections: 3 items left out")
      context = { feed: "Shopify collections", left_out: { image_missing: 1, title_missing: 1, not_an_object: 1 } }
      expect(opts).to include(handled: true, severity: :warning, context: context)
    end

    it "reports nothing when every collection is usable" do
      allow(Rails.error).to receive(:report)
      stub_collections(usable_node)
      get root_path
      expect(Rails.error).not_to have_received(:report)
    end

    it "shows only the store card when the collections are not a list" do
      stub_collection_nodes({ "a" => 1 })
      allow(Rails.logger).to receive(:error)
      get root_path
      expect(response).to have_http_status(:ok)
      expect(store_links).to eq(["https://makerstore.ca"])
      expect(Rails.logger).to have_received(:error)
        .with("Failed to fetch Shopify collections: collections is not a list")
    end
  end
end
