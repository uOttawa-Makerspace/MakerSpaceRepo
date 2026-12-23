# frozen_string_literal: true

require "rails_helper"

RSpec.describe LockerOption, type: :model do
  describe "the stored settings" do
    before { described_class.delete_all }

    def stored = described_class.order(:name).pluck(:name, :value)

    it "read as off and unlinked without a row, and reading stores none" do
      expect([described_class.lockers_enabled, described_class.locker_product_link]).to eq([false, nil])
      expect(described_class.locker_product).not_to be_unavailable
      expect(stored).to eq([])
    end

    it "are stored in one row each, the first time and after" do
      described_class.lockers_enabled = true
      described_class.lockers_enabled = false
      described_class.locker_product_link = "gid://shopify/Product/1"
      described_class.locker_product_link = "gid://shopify/Product/2"

      expect(stored).to eq([["locker_product_link", "gid://shopify/Product/2"], ["lockers_enabled", "f"]])
    end

    it "refuse a link that is not a product's gid out loud and keep the stored one" do
      described_class.locker_product_link = "gid://shopify/Product/1"

      expect { described_class.locker_product_link = "gid://shopify/Product/abc" }.to raise_error(ActiveRecord::RecordInvalid)
      expect(described_class.locker_product_link).to eq("gid://shopify/Product/1")
    end

    it "are refused a second row for a name by the database" do
      expect { described_class.insert_all!([{ name: "twice" }, { name: "twice" }]) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe "the photos in .locker_product_info" do
    let(:gid) { "gid://shopify/Product/1" }
    let(:info) { described_class.locker_product_info }

    before { described_class.locker_product_link = gid }

    def shopify_answers(product) = allow(Payments::ShopifyCatalog).to receive(:product).with(gid).and_return(product)

    it "reads the photo of the product and of each variant where the query asks for it" do
      shopify_answers(shopify_locker_product(gid, photo: "https://cdn.example/lockers.jpg", variants: [
                                               shopify_locker_variant("v1", photo: "https://cdn.example/small.jpg"),
                                               shopify_locker_variant("v2")
                                             ]))

      expect(info[:image]).to eq("https://cdn.example/lockers.jpg")
      images = info[:variants].transform_values { |v| v[:image] }
      expect(images).to eq("v1" => "https://cdn.example/small.jpg", "v2" => nil)
    end

    it "has no photo for media without a picture" do
      product = shopify_locker_product(gid, variants: [])
      product["media"] = { "nodes" => [{ "preview" => { "image" => nil } }] }
      shopify_answers(product)

      expect(info[:image]).to be_nil
    end

    it "keeps only the details the pages read" do
      shopify_answers(shopify_locker_product(gid, variants: []))

      expect(info.keys).to contain_exactly(:title, :status, :id, :image, :variants)
    end
  end

  describe ".locker_product_info" do
    let(:gid) { "gid://shopify/Product/1" }
    let(:product) do
      { "id" => gid, "title" => "Locker", "status" => "ACTIVE",
        "media" => { "nodes" => [] },
        "variants" => { "nodes" => [{ "id" => "v1", "displayName" => "Small", "title" => "S", "price" => "10.00",
                                      "sku" => "S1", "media" => { "nodes" => [] } }] } }
    end

    before { described_class.locker_product_link = gid }

    it "returns the product details with its variants" do
      allow(Payments::ShopifyCatalog).to receive(:product).with(gid).and_return(product)
      info = described_class.locker_product_info
      expect(info).to include(title: "Locker", id: gid)
      expect(info[:variants]["v1"]).to include(displayName: "Small", price: "10.00")
    end

    it "returns nil and reports once when Shopify raises" do
      allow(Payments::ShopifyCatalog).to receive(:product).and_raise(Faraday::ConnectionFailed, "down")
      expect(Rails.error).to receive(:report).once
        .with(instance_of(Faraday::ConnectionFailed), hash_including(handled: true, context: hash_including(source: "locker_option.locker_product_info")))
      expect(described_class.locker_product_info).to be_nil
    end

    it "returns nil and reports when Shopify has no such product" do
      allow(Payments::ShopifyCatalog).to receive(:product).and_return(nil)
      expect(Rails.error).to receive(:report).once
        .with(instance_of(LockerOption::LockerProductMissing), hash_including(handled: true))
      expect(described_class.locker_product_info).to be_nil
    end

    it "returns nil without calling Shopify when no link is stored" do
      described_class.find_by(name: described_class::LOCKER_PRODUCT_LINK).update_columns(value: nil)
      expect(Payments::ShopifyCatalog).not_to receive(:product)
      expect(described_class.locker_product_info).to be_nil
    end
  end

  describe ".locker_product_info details", mutant_expression: "LockerOption.locker_product_info" do
    let(:gid) { "gid://shopify/Product/1" }

    def media(*urls)
      { "nodes" => urls.map { |url| { "preview" => { "image" => { "url" => url, "altText" => nil } } } } }
    end

    def variant(id, images:)
      { "id" => id, "displayName" => "Locker - #{id}", "title" => id.upcase, "price" => "12.50", "sku" => "SKU-#{id}",
        "media" => media(*images) }
    end

    def stub_product(media:, variants:)
      allow(Payments::ShopifyCatalog).to receive(:product).with(gid).and_return(
        "id" => gid, "title" => "Lockers", "status" => "DRAFT", "media" => media, "variants" => { "nodes" => variants }
      )
    end

    before { described_class.locker_product_link = gid }

    it "gives the fields of the product and of each variant, keyed by variant id" do
      stub_product(media: media("first.png", "second.png"),
                   variants: [variant("v1", images: %w[v1.png]), variant("v2", images: [])])

      info = described_class.locker_product_info

      expect(info).to include(title: "Lockers", status: "DRAFT", id: gid, image: "first.png")
      expect(info[:variants].keys).to eq(%w[v1 v2])
      %w[v1 v2].each do |id|
        expect(info[:variants][id]).to include(id: id, displayName: "Locker - #{id}", title: id.upcase,
                                               price: "12.50", sku: "SKU-#{id}")
      end
    end

    it "has no image when the product has no media, or media without a preview image" do
      [media, { "nodes" => [{}] }, { "nodes" => [{ "preview" => {} }] },
       { "nodes" => [{ "preview" => { "image" => nil } }] }].each do |shape|
        stub_product(media: shape, variants: [])
        expect(described_class.locker_product_info).to include(image: nil, variants: {})
      end
    end

    it "has no variant image when its media has no preview" do
      stub_product(media: media, variants: [variant("v1", images: []).merge("media" => { "nodes" => [{}] })])

      expect(described_class.locker_product_info[:variants]["v1"]).to include(image: nil)
    end

    it "reports a link Shopify has no product for, saying so" do
      allow(Payments::ShopifyCatalog).to receive(:product).and_return(nil)
      reports = []
      allow(Rails.error).to receive(:report) { |error, **| reports << error }

      expect(described_class.locker_product_info).to be_nil
      expect(reports.map(&:message)).to eq(["Shopify has no product for the locker product link"])
    end
  end

  describe "the lockers switch" do
    def stored = described_class.where(name: described_class::LOCKERS_ENABLED).pluck(:value)

    it "is off until it is turned on" do
      expect(described_class.lockers_enabled).to be(false)
    end

    it "leaves the other options alone" do
      other = described_class.create!(name: "another option", value: "kept")

      described_class.lockers_enabled = true
      described_class.lockers_enabled = false

      expect(other.reload.value).to eq("kept")
    end

    it "stores one row, on or off, for any truthy or falsy value" do
      described_class.lockers_enabled = "yes"
      expect(stored).to eq(["t"])
      expect(described_class.lockers_enabled).to be(true)

      described_class.lockers_enabled = nil
      expect(stored).to eq(["f"])
      expect(described_class.lockers_enabled).to be(false)

      described_class.lockers_enabled = true
      expect(stored).to eq(["t"])
    end
  end
end
