# frozen_string_literal: true

require "rails_helper"

# The locker pages read the locker product (its variants and their prices) from Shopify. When Shopify does not answer,
# the pages still render and say the price and product details could not be loaded, instead of failing; when it
# answers, they show each size's price. Shopify is stubbed at the catalogue boundary (no network).
RSpec.describe "Locker pages when Shopify does not answer", type: :request,
  mutant_expression: ["LockerProduct*", "LockerOption.locker_product", "LockersController*",
                      "LockerRentalsController*"] do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }
  let(:product_gid) { "gid://shopify/Product/1" }
  let(:variant_gid) { "gid://shopify/ProductVariant/1" }
  let!(:size) { create(:locker_size, size: "Small", shopify_gid: variant_gid) }
  let!(:locker) { create(:locker, specifier: "77", locker_size: size) }
  let(:unavailable) { "The locker price and product details could not be loaded from Shopify right now." }

  let(:product) do
    { "id" => product_gid, "title" => "Lockers", "status" => "ACTIVE", "media" => { "nodes" => [] },
      "variants" => { "nodes" => [{ "id" => variant_gid, "displayName" => "Lockers - Small", "title" => "Small",
                                    "price" => "12.34", "sku" => "S1", "media" => { "nodes" => [] } }] } }
  end

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
  end

  def text
    Nokogiri::HTML(response.body).text.squish
  end

  before do
    LockerOption.where(name: [LockerOption::LOCKER_PRODUCT_LINK, LockerOption::LOCKERS_ENABLED]).delete_all
    LockerOption.lockers_enabled = true
    LockerOption.locker_product_link = product_gid
  end

  context "when Shopify does not answer" do
    before { allow(Payments::ShopifyCatalog).to receive(:product).and_raise(Faraday::ConnectionFailed, "down") }

    it "renders the lockers dashboard and says the product could not be loaded" do
      log_in!(admin)
      get lockers_path
      expect(response).to have_http_status(:ok)
      expect(text).to include(unavailable, "#77")
    end

    it "renders a locker and says the product could not be loaded" do
      log_in!(admin)
      get locker_path(locker)
      expect(response).to have_http_status(:ok)
      expect(text).to include(unavailable, "Locker 77")
    end

    it "re-renders the dashboard for a refused locker, creating nothing" do
      log_in!(admin)
      expect { post lockers_path, params: { locker: { specifier: "77", locker_size_id: size.id } } }
        .not_to change(Locker, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(text).to include(unavailable, "Specifier has already been taken")
    end

    it "re-renders a locker for a refused edit, changing nothing" do
      log_in!(admin)
      create(:locker, specifier: "78", locker_size: size)
      patch locker_path(locker), params: { locker: { specifier: "78" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(text).to include(unavailable)
      expect(locker.reload.specifier).to eq("77")
    end

    it "shows members the request form with the price marked unavailable, not an empty price" do
      log_in!(member)
      get new_locker_rental_path
      expect(response).to have_http_status(:ok)
      expect(text).to include("Price unavailable right now")
      expect(text).not_to include("$ per semester")
    end
  end

  context "when no locker product is linked" do
    before do
      LockerOption.find_by(name: LockerOption::LOCKER_PRODUCT_LINK).update_columns(value: nil)
      allow(Payments::ShopifyCatalog).to receive(:product)
    end

    it "renders the dashboard without asking Shopify or blaming it" do
      log_in!(admin)
      get lockers_path
      expect(response).to have_http_status(:ok)
      expect(text).to include("Currently linked with nothing", "#77")
      expect(text).not_to include(unavailable)
      expect(Payments::ShopifyCatalog).not_to have_received(:product)
    end
  end

  context "when Shopify answers" do
    before { allow(Payments::ShopifyCatalog).to receive(:product).with(product_gid).and_return(product) }

    it "shows the variant price on the dashboard, with no unavailable notice" do
      log_in!(admin)
      get lockers_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("12.34")
      expect(text).not_to include(unavailable)
    end

    it "gives a locker's size select its variant, price included" do
      log_in!(admin)
      get locker_path(locker)
      expect(response).to have_http_status(:ok)
      option = Nokogiri::HTML(response.body).at_css("select#locker_locker_size_id option[value='#{size.id}']")
      expect(JSON.parse(option["data-data"])).to include("price" => "12.34", "sku" => "S1")
      expect(text).not_to include(unavailable)
    end

    it "shows members the price per semester" do
      log_in!(member)
      get new_locker_rental_path
      expect(text).to include("$12.34 per semester")
    end
  end
end
