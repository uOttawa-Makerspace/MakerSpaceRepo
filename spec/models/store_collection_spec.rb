# frozen_string_literal: true

require "rails_helper"

image = { "url" => "https://a.test/i.png" }.freeze

RSpec.describe StoreCollection, type: :model, mutant_expression: "StoreCollection*" do
  let(:node) do
    { "handle" => "filament", "title" => "Filament", "image" => { "url" => "https://cdn.example.test/f.png" } }
  end

  before do
    allow(Rails.error).to receive(:report)
    allow(Rails.logger).to receive(:warn)
  end

  it "reads a node into a collection linking to the store" do
    expect(described_class.usable([node])).to eq(
      [described_class.new(title: "Filament", url: "https://makerstore.ca/collections/filament",
                           image_url: "https://cdn.example.test/f.png")]
    )
  end

  it "keeps the order of the nodes" do
    other = node.merge("handle" => "resin", "title" => "Resin")
    expect(described_class.usable([other, node]).map(&:title)).to eq(%w[Resin Filament])
  end

  it "raises Unreadable when the nodes are not a list" do
    [nil, {}, "x"].each do |value|
      expect { described_class.usable(value) }.to raise_error(FeedItems::Unreadable, "collections is not a list")
    end
  end

  {
    "is not an object" => ["text", :not_an_object],
    "has no handle" => [{ "title" => "T", "image" => image }, :handle_missing],
    "has a blank handle" => [{ "handle" => " ", "title" => "T", "image" => image },
                             :handle_missing],
    "has a handle that is not text" => [{ "handle" => 5, "title" => "T", "image" => image },
                                        :handle_missing],
    "has no title" => [{ "handle" => "h", "image" => image }, :title_missing],
    "has a blank title" => [{ "handle" => "h", "title" => "", "image" => image },
                            :title_missing],
    "has a title that is not text" => [{ "handle" => "h", "title" => ["T"], "image" => image },
                                       :title_missing],
    "has no image" => [{ "handle" => "h", "title" => "T" }, :image_missing],
    "has an image that is not an object" => [{ "handle" => "h", "title" => "T", "image" => "https://a.test/i.png" },
                                             :image_missing],
    "has an image without a url" => [{ "handle" => "h", "title" => "T", "image" => {} }, :image_missing],
    "has an image url that is not http(s)" =>
      [{ "handle" => "h", "title" => "T", "image" => { "url" => "javascript:alert(1)" } }, :image_missing]
  }.each do |shape, (bad, reason)|
    it "leaves out a node that #{shape}, keeping the others, and reports the reason" do
      expect(described_class.usable([bad, node]).map(&:title)).to eq(["Filament"])
      expect(Rails.logger).to have_received(:warn).with("Shopify collections: 1 items left out (#{reason}: 1)")
    end
  end

  it "reports nothing when every node is usable" do
    described_class.usable([node])
    expect(Rails.error).not_to have_received(:report)
  end

  describe "nodes and lists that are subclasses of Hash, Array and String" do
    let(:indifferent) { ActiveSupport::HashWithIndifferentAccess.new(node) }

    it "reads a node that is a Hash subclass, with an image that is a Hash subclass" do
      nested = indifferent.merge("image" => ActiveSupport::HashWithIndifferentAccess.new(node["image"]))
      expect(described_class.usable([nested]).map(&:title)).to eq(["Filament"])
    end

    it "reads a list that is an Array subclass" do
      list = Class.new(Array).new([node])
      expect(described_class.usable(list).map(&:title)).to eq(["Filament"])
    end

    it "reads a handle and a title that are String subclasses" do
      string = Class.new(String)
      subclassed = node.merge("handle" => string.new("filament"), "title" => string.new("Filament"))
      expect(described_class.usable([subclassed]).map(&:url)).to eq(["https://makerstore.ca/collections/filament"])
    end

    it "treats an image that is an Array as no image" do
      expect(described_class.usable([node.merge("image" => [{ "url" => "https://a.test/i.png" }])])).to eq([])
    end
  end
end
