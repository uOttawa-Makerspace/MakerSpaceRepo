# frozen_string_literal: true

require "rails_helper"

RSpec.describe LockerProduct, type: :model do
  let(:variant) { { id: "v1", displayName: "Lockers - Small", price: "12.34", sku: "S1" } }
  let(:info) { { title: "Lockers", status: "ACTIVE", variants: { "v1" => variant } } }

  context "with the product from Shopify" do
    subject(:product) { described_class.new(info, linked: true) }

    it "is available, with its details, variants and prices" do
      expect(product).not_to be_unavailable
      expect(product[:title]).to eq("Lockers")
      expect(product.variants).to eq("v1" => variant)
      expect(product.variant("v1")).to eq(variant)
      expect(product.price("v1")).to eq("12.34")
    end

    it "knows no variant or price for a gid the product does not have" do
      expect(product.variant("other")).to eq({})
      expect(product.variant(nil)).to eq({})
      expect(product.price("other")).to be_nil
    end
  end

  it "has no variants when Shopify gave none" do
    expect(described_class.new({ title: "Lockers" }, linked: true).variants).to eq({})
  end

  context "when Shopify did not answer" do
    subject(:product) { described_class.new(nil, linked: true) }

    it "is unavailable, with no details, variants or prices" do
      expect(product).to be_unavailable
      expect(product[:title]).to be_nil
      expect(product.variants).to eq({})
      expect(product.variant("v1")).to eq({})
      expect(product.price("v1")).to be_nil
    end
  end

  it "is not unavailable when no product is linked" do
    expect(described_class.new(nil, linked: false)).not_to be_unavailable
  end

  describe "LockerOption.locker_product" do
    before { LockerOption.locker_product_link = "gid://shopify/Product/1" }

    it "wraps the product details of the linked product" do
      allow(LockerOption).to receive(:locker_product_info).and_return(info)
      expect(LockerOption.locker_product.price("v1")).to eq("12.34")
      expect(LockerOption.locker_product).not_to be_unavailable
    end

    it "is unavailable when the linked product could not be read" do
      allow(Payments::ShopifyCatalog).to receive(:product).and_raise(Faraday::ConnectionFailed, "down")
      expect(LockerOption.locker_product).to be_unavailable
    end

    it "is not unavailable when no product is linked" do
      LockerOption.find_by(name: LockerOption::LOCKER_PRODUCT_LINK).update_columns(value: nil)
      expect(LockerOption.locker_product).not_to be_unavailable
    end
  end
end
