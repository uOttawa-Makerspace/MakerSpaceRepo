# frozen_string_literal: true

require "rails_helper"

# Characterization of LockersController and LockerSizesController over real
# HTTP (chunk 7). The Shopify product lookup is stubbed (no network).
RSpec.describe "Lockers and locker sizes admin", type: :request,
  mutant_expression: ["LockersController*", "LockerSizesController*"] do
  let(:admin) { create(:user, :admin) }
  let(:staff) { create(:user, :staff) }
  let(:regular) { create(:user, :regular_user) }

  def log_in!(user)
    post login_authentication_path,
         params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
  end

  before do
    allow(LockerOption).to receive(:locker_product_info).and_return({ variants: {} })
    LockerOption.where(name: [LockerOption::LOCKER_PRODUCT_LINK, LockerOption::LOCKERS_ENABLED]).delete_all
  end

  describe "access matrix" do
    it "sends guests to the login page, back to the page they asked for" do
      get lockers_path
      expect(response).to redirect_to(login_path(back_to: "/lockers"))

      expect { post locker_sizes_path, params: { locker_size: { size: "X", shopify_gid: "g" } } }
        .not_to change(LockerSize, :count)
      expect(response).to redirect_to(login_path)
    end

    it "redirects non-admins (regular and staff) to / on lockers#index, with the no-access message" do
      [regular, staff].each do |user|
        log_in!(user)
        get lockers_path
        expect(response).to redirect_to("/")
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end
    end

    it "redirects non-admins on every lockers action, with the no-access message, and changes nothing" do
      locker = create(:locker)
      size = create(:locker_size)
      [regular, staff].each do |user|
        log_in!(user)
        expect { post lockers_path, params: { locker: { specifier: "Z-1", locker_size_id: size.id } } }
          .not_to change(Locker, :count)
        expect(response).to redirect_to("/")
        expect(flash[:alert]).to eq("You don't have access to that page.")
        expect { delete locker_path(locker) }.not_to change(Locker, :count)
        expect(response).to redirect_to("/")
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end
    end

    it "refuses the settings of the lockers page to guests and non-admins, and stores nothing" do
      save_settings = lambda do |target|
        expect { put price_lockers_path, params: { value: "9" } }.not_to change(LockerOption, :count)
        expect(response).to redirect_to(target)
        expect { put enabled_lockers_path, params: { value: "t" } }.not_to change(LockerOption, :count)
        expect(response).to redirect_to(target)
      end

      save_settings.call(login_path)
      [regular, staff].each do |user|
        log_in!(user)
        save_settings.call("/")
      end
    end

    it "refuses to delete a locker size that has lockers, redirecting with the reason" do
      log_in!(create(:user, :admin))
      locker = create(:locker)
      expect { delete locker_size_path(locker.locker_size) }.not_to change(LockerSize, :count)
      expect(response).to redirect_to(lockers_path)
      expect(flash[:alert]).to include("lockers")
    end

    it "deletes a locker size that has no lockers" do
      log_in!(create(:user, :admin))
      size = create(:locker_size)
      expect { delete locker_size_path(size) }.to change(LockerSize, :count).by(-1)
      expect(response).to redirect_to(lockers_path)
      expect(flash[:alert]).to be_nil
    end

    it "redirects non-admins away from locker_sizes mutations and does not apply them" do
      size = create(:locker_size)
      log_in!(staff)
      expect { post locker_sizes_path, params: { locker_size: { size: "X", shopify_gid: "g" } } }
        .not_to change(LockerSize, :count)
      expect(response).to redirect_to("/")
      expect { delete locker_size_path(size) }.not_to change(LockerSize, :count)
      expect(response).to redirect_to("/")
    end
  end

  describe "LockersController as admin" do
    before { log_in!(admin) }

    it "GET index renders the inventory" do
      create(:locker, specifier: "A-100")
      get lockers_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("A-100")
    end

    it "GET index shows the store photos with an empty alt beside their visible titles, loaded when in view" do
      variant = { title: "Small", sku: "S1", id: "gid://shopify/ProductVariant/1", price: "10.00",
                  displayName: "Lockers - Small", image: "https://img.example.test/variant.png" }
      allow(LockerOption).to receive(:locker_product_info).and_return(
        { title: "Lockers", status: "ACTIVE", id: "gid://shopify/Product/1", price: "10.00",
          image: "https://img.example.test/product.png", variants: { variant[:id] => variant } }
      )
      get lockers_path
      page = Nokogiri::HTML(response.body)
      product = page.at_css("img[src='https://img.example.test/product.png']")
      variant_img = page.at_css("img[src='https://img.example.test/variant.png']")
      expect([product&.[]("alt"), variant_img&.[]("alt")]).to eq(["", ""])
      expect([product["loading"], variant_img["loading"]]).to eq(%w[lazy lazy])
      expect(page.text).to include("Lockers", "Small")
    end

    it "GET index shows a price for each variant and none for the main product, which has none" do
      gid = "gid://shopify/Product/1"
      LockerOption.locker_product_link = gid
      allow(LockerOption).to receive(:locker_product_info).and_call_original
      allow(Payments::ShopifyCatalog).to receive(:product).with(gid).and_return(
        shopify_locker_product(gid, variants: [shopify_locker_variant("v1", price: "10.00")])
      )
      get lockers_path

      cards = "#collapseLockerOptions .card .card-body > p.card-text:last-of-type"
      main, variant = Nokogiri::HTML(response.body).css(cards)
      expect(main.text.squish).to eq("Status ACTIVE Product ID #{gid} Variants attached 1")
      expect(variant.text.squish).to include("Received pricing 10.00 CAD")
    end

    it "GET show renders a locker" do
      locker = create(:locker, specifier: "B-200")
      get locker_path(locker)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("B-200")
    end

    it "GET show 404s for an unknown id" do
      get locker_path(id: 999_999_999)
      expect(response).to have_http_status(:not_found)
    end

    it "POST create refuses an audience outside the list with a message and creates nothing" do
      size = create(:locker_size)
      expect do
        post lockers_path, params: { locker: { specifier: "C-9", locker_size_id: size.id, audience: "bogus" } }
      end.not_to change(Locker, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to include("Audience Selection is not valid.")
    end

    it "POST create makes a locker, flashes and redirects to it" do
      size = create(:locker_size)
      expect do
        post lockers_path, params: { locker: { specifier: "C-1", locker_size_id: size.id, audience: "gng" } }
      end.to change(Locker, :count).by(1)
      locker = Locker.find_by(specifier: "C-1")
      expect(response).to redirect_to(locker_path(locker))
      expect(flash[:notice]).to eq("Created locker #C-1")
      expect(locker.audience).to eq("gng")
    end

    it "POST create with a duplicate specifier re-renders index with 422 and an alert" do
      existing = create(:locker, specifier: "C-2")
      expect do
        post lockers_path, params: { locker: { specifier: "C-2", locker_size_id: existing.locker_size_id } }
      end.not_to change(Locker, :count)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(flash[:alert]).to eq("The locker could not be saved: Specifier has already been taken")
    end

    it "POST create that fails shows the alert on the full index page, with the lockers and store sizes" do
      variant = { title: "Small", sku: "S1", id: "gid://shopify/ProductVariant/1", price: "10.00",
                  displayName: "Lockers - Small" }
      allow(LockerOption).to receive(:locker_product_info).and_return(
        { title: "Lockers", status: "ACTIVE", id: "gid://shopify/Product/1", price: "10.00",
          variants: { variant[:id] => variant } }
      )
      size = create(:locker_size, size: "Small", shopify_gid: variant[:id])
      create(:locker, specifier: "C-4", locker_size: size)
      create(:locker, specifier: "C-5", locker_size: size)

      post lockers_path, params: { locker: { specifier: "C-4", locker_size_id: size.id } }

      expect(response).to have_http_status(:unprocessable_entity)
      page = Nokogiri::HTML(response.body)
      expect(page.text).to include("The locker could not be saved: Specifier has already been taken")
      expect(page.css("#locker_inventory_table tbody").text).to include("C-4", "C-5")
      expect(page.text).to include("Linked to", "S1")
    end

    it "POST create with a duplicate specifier does not show its alert on the next page" do
      existing = create(:locker, specifier: "C-3")
      post lockers_path, params: { locker: { specifier: "C-3", locker_size_id: existing.locker_size_id } }
      expect(response.body).to include("Specifier has already been taken")

      get lockers_path
      expect(response.body).not_to include("Specifier has already been taken")
    end

    it "PATCH update changes notes (HTML redirect, JSON 204) and 422s when invalid" do
      locker = create(:locker, specifier: "D-1")
      patch locker_path(locker), params: { locker: { notes: "dented" } }
      expect(response).to redirect_to(locker_path(locker))
      expect(flash[:notice]).to eq("Locker updated successfully")
      expect(locker.reload.notes).to eq("dented")

      patch locker_path(locker, format: :json), params: { locker: { notes: "dented 2" } }
      expect(response).to have_http_status(:no_content)

      other = create(:locker, specifier: "D-2")
      patch locker_path(locker), params: { locker: { specifier: other.specifier } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to eq("The locker could not be saved: Specifier has already been taken")
      expect(locker.reload.specifier).to eq("D-1")

      patch locker_path(locker, format: :json), params: { locker: { specifier: other.specifier } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["specifier"]).to eq(["has already been taken"])
      expect(locker.reload.specifier).to eq("D-1")
    end

    it "DELETE destroy of a locker with history names the locker and the reason" do
      rental = create(:locker_rental, :active)
      delete locker_path(rental.locker)
      expect(flash[:alert]).to start_with("Locker #{rental.locker.specifier} was not deleted: ")
    end

    it "DELETE destroy of a locker with history names the locker and the refusal, in French too" do
      rental = create(:locker_rental, :active)
      locker = rental.locker
      delete locker_path(locker)
      expect(flash[:alert])
        .to eq("Locker #{locker.specifier} was not deleted: This locker has rental history " \
               "and cannot be deleted. Mark it as not available instead.")
      delete locker_path(locker), params: { locale: "fr" }
      expect(flash[:alert]).to start_with("Le casier #{locker.specifier} n'a pas été supprimé")
      expect(Locker.exists?(locker.id)).to be(true)
    end

    it "DELETE destroy removes a locker that never had a rental" do
      locker = create(:locker)
      expect { delete locker_path(locker) }.to change(Locker, :count).by(-1)
      expect(response).to redirect_to(lockers_path)
      expect(flash[:notice]).to eq("Locker removed")
    end

    it "DELETE destroy refuses a locker with rental history (even a cancelled one, or one with payments): nothing is deleted" do
      rental = create(:locker_rental, :active)
      create(:locker_payment, locker_rental: rental)
      cancelled = create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) }
      [rental, cancelled].each do |r|
        expect { delete locker_path(r.locker) }.not_to change { [Locker.count, LockerRental.count, LockerPayment.count] }
        expect(response).to redirect_to(locker_path(r.locker))
        expect(flash[:alert]).to include("rental history").and include("was not deleted")
      end
    end

    it "POST create_multiple builds the range and rejects end < start" do
      size = create(:locker_size)
      expect do
        post create_multiple_lockers_path,
             params: { range_start: "300", range_end: "302", locker_size_id: size.id }
      end.to change(Locker, :count).by(3)
      expect(response).to redirect_to(lockers_path(anchor: "lockerInventory"))
      expect(flash[:notice]).to eq("Lockers created")

      expect do
        post create_multiple_lockers_path,
             params: { range_start: "312", range_end: "310", locker_size_id: size.id }
      end.not_to change(Locker, :count)
      expect(flash[:alert]).to eq("Enter a first and last locker number, the last not smaller than the first")
    end

    it "POST create_multiple compares the range ends as numbers, so 9 to 10 is made" do
      size = create(:locker_size)
      expect do
        post create_multiple_lockers_path, params: { range_start: "9", range_end: "10", locker_size_id: size.id }
      end.to change(Locker, :count).by(2)
      expect(Locker.pluck(:specifier)).to match_array(%w[9 10])
    end

    it "POST create_multiple makes one locker for a one-number range" do
      size = create(:locker_size)
      expect do
        post create_multiple_lockers_path, params: { range_start: "50", range_end: "50", locker_size_id: size.id }
      end.to change(Locker, :count).by(1)
      expect(flash[:notice]).to eq("Lockers created")
    end

    it "POST create_multiple answers a range that is not numbers with a message and makes nothing" do
      size = create(:locker_size)
      expect do
        post create_multiple_lockers_path, params: { range_start: "a", range_end: "", locker_size_id: size.id }
      end.not_to change(Locker, :count)
      expect(flash[:alert]).to start_with("Enter a first and last locker number")
    end

    it "POST create_multiple only redirects, so it does not ask Shopify for the locker product" do
      allow(LockerOption).to receive(:locker_product_info).and_call_original
      LockerOption.locker_product_link = "gid://shopify/Product/123"
      allow(Payments::ShopifyCatalog).to receive(:product).and_return(nil)
      size = create(:locker_size)

      post create_multiple_lockers_path, params: { range_start: "60", range_end: "61", locker_size_id: size.id }
      expect(response).to redirect_to(lockers_path(anchor: "lockerInventory"))
      post create_multiple_lockers_path, params: { range_start: "9", range_end: "8", locker_size_id: size.id }
      expect(response).to redirect_to(lockers_path(anchor: "lockerInventory"))
      expect(Payments::ShopifyCatalog).not_to have_received(:product)

      get locker_path(Locker.find_by!(specifier: "60"))
      expect(Payments::ShopifyCatalog).to have_received(:product).with("gid://shopify/Product/123")
    end

    it "POST create_multiple lists the skipped numbers in numeric order with the reason" do
      size = create(:locker_size)
      %w[2 10].each { |n| create(:locker, specifier: n) }
      post create_multiple_lockers_path, params: { range_start: "1", range_end: "11", locker_size_id: size.id }
      expect(flash[:alert]).to eq("Some lockers were not created. 2 and 10: Specifier has already been taken.")
    end

    it "PATCH bulk_edit updates or deletes the selected ids" do
      a = create(:locker)
      b = create(:locker)
      patch bulk_edit_lockers_path, params: { id: [a.id, b.id], locker: { notes: "bulk" } }
      expect(response).to redirect_to(lockers_path(anchor: "lockerInventory"))
      expect(flash[:notice]).to eq("Lockers updated")
      expect([a, b].map { |l| l.reload.notes }).to eq(%w[bulk bulk])

      expect do
        patch bulk_edit_lockers_path,
              params: { id: [a.id], bulk_delete: "1", locker: { notes: "x" } }
      end.to change(Locker, :count).by(-1)
      expect(flash[:notice]).to eq("Selected lockers deleted")
    end

    it "GET index names the bulk edit size field so the form submits it under locker" do
      log_in!(admin)
      create(:locker)
      get lockers_path
      form = Nokogiri::HTML(response.body).at_css("#lockerBulkEditModal form")
      expect(form.at_css("select")["name"]).to eq("locker[locker_size_id]")
    end

    it "PATCH bulk_edit with no size chosen changes no locker and says so" do
      size = create(:locker_size)
      lockers = create_list(:locker, 2, locker_size: size)
      patch bulk_edit_lockers_path, params: { id: lockers.map(&:id), locker: { locker_size_id: "" } }
      expect(lockers.map { |l| l.reload.locker_size_id }).to all(eq(size.id))
      expect(Locker.count).to eq(2)
      expect(flash[:alert]).to start_with("Some lockers were not updated. ")
      expect(flash[:alert]).to include("Locker size")
    end

    it "PATCH bulk_edit with no locker selected refuses and changes nothing" do
      locker = create(:locker, notes: "keep")
      [{}, { id: [""] }, { id: [] }].each do |selection|
        patch bulk_edit_lockers_path, params: selection.merge(locker: { notes: "bulk" })
        expect(response).to redirect_to(lockers_path(anchor: "lockerInventory"))
        expect(flash[:notice]).to be_nil
        expect(flash[:alert]).to eq("Select at least one locker.")
        expect(locker.reload.notes).to eq("keep")
      end
      expect { patch bulk_edit_lockers_path, params: { bulk_delete: "1" } }.not_to change(Locker, :count)
      expect(flash[:alert]).to eq("Select at least one locker.")
    end

    it "PATCH update answers an invalid JSON edit with the field errors and the sentence to show as error" do
      locker = create(:locker, specifier: "E-1")
      other = create(:locker, specifier: "E-2")
      patch locker_path(locker, format: :json), params: { locker: { specifier: other.specifier } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body).to eq(
        "specifier" => ["has already been taken"],
        "error" => "The locker could not be saved: Specifier has already been taken"
      )
    end

    it "POST create_multiple names the lockers it could not create instead of saying all were created" do
      size = create(:locker_size)
      create(:locker, specifier: "401")
      expect do
        post create_multiple_lockers_path, params: { range_start: "400", range_end: "402", locker_size_id: size.id }
      end.to change(Locker, :count).by(2)
      expect(flash[:notice]).to be_nil
      expect(flash[:alert]).to eq("Some lockers were not created. 401: Specifier has already been taken.")
    end

    it "PATCH bulk_edit names the lockers it could not update and why" do
      a = create(:locker, specifier: "501")
      b = create(:locker, specifier: "502")
      patch bulk_edit_lockers_path, params: { id: [a.id, b.id], locker: { specifier: "501" } }
      expect(flash[:notice]).to be_nil
      expect(flash[:alert]).to eq("Some lockers were not updated. 502: Specifier has already been taken.")
    end

    it "names the lockers it could not create and why in French" do
      create(:locker, specifier: "401")
      post create_multiple_lockers_path,
           params: { range_start: "401", range_end: "402", locker_size_id: create(:locker_size).id, locale: "fr" }
      expect(flash[:alert]).to eq("Certains casiers n'ont pas été créés. 401: Numéro du casier n'est pas disponible.")
    end

    it "says the range is wrong in French" do
      post create_multiple_lockers_path, params: { range_start: "9", range_end: "8", locker_size_id: create(:locker_size).id, locale: "fr" }
      expect(flash[:alert]).to eq("Indiquez un premier et un dernier numéro de casier, le dernier n'étant pas inférieur au premier")
    end

    it "DELETE destroy refuses a locker that someone listed as preferred (preferred_locker_id) and deletes nothing" do
      locker = create(:locker)
      request = create(:locker_rental, :reviewing, preferred_locker: locker)
      expect { delete locker_path(locker) }.not_to change { [Locker.count, LockerRental.count] }
      expect(flash[:alert]).to include("rental history")
      expect(Locker.exists?(locker.id)).to be true
      expect(request.reload.preferred_locker_id).to eq(locker.id)
    end

    it "PATCH bulk_edit bulk_delete does not raise on a locker with no specifier when reporting the refused ones" do
      used = create(:locker_rental, :active).locker
      nameless = create(:locker_rental, :active).locker
      nameless.update_columns(specifier: nil)
      patch bulk_edit_lockers_path, params: { id: [used.id, nameless.id], bulk_delete: "1" }
      expect(response).to redirect_to(lockers_path(anchor: "lockerInventory"))
      expect(flash[:alert]).to include(used.specifier).and include("##{nameless.id}")
    end

    it "PATCH bulk_edit bulk_delete refuses, and reports, the lockers with rental history and deletes the others" do
      free = create(:locker)
      used = create(:locker_rental, :active).locker
      patch bulk_edit_lockers_path, params: { id: [free.id, used.id], bulk_delete: "1" }
      expect(Locker.exists?(free.id)).to be false
      expect(Locker.exists?(used.id)).to be true
      expect(LockerRental.where(locker_id: used.id)).to exist
      expect(flash[:alert]).to include(used.specifier)
      expect(flash[:notice]).to be_nil
    end

    it "PUT price stores the product gid; PUT enabled toggles the sitewide switch" do
      put price_lockers_path, params: { value: "12345" }
      expect(response).to redirect_to(lockers_path)
      expect(flash[:alert]).to be_nil
      expect(LockerOption.find_by(name: "locker_product_link").value).to eq("gid://shopify/Product/12345")

      put enabled_lockers_path, params: { value: "t" }
      expect(LockerOption.lockers_enabled).to be true
      put enabled_lockers_path, params: { value: "nope" }
      expect(response).to redirect_to(lockers_path)
      expect(LockerOption.lockers_enabled).to be false
    end

    it "pages that only read the settings store nothing" do
      expect do
        get root_path
        get lockers_path
      end.not_to change(LockerOption, :count).from(0)
      expect(response).to have_http_status(:ok)
    end

    describe "PUT price with something that is not a product link" do
      before do
        put price_lockers_path, params: { value: "12345" }
        allow(Rails.error).to receive(:report)
      end

      {
        "an empty value, as the page sends for a link without a product number" => { value: "" },
        "no value" => {},
        "letters" => { value: "abc" },
        "a list" => { value: ["1"] },
        "a hash" => { value: { id: "1" } }
      }.each do |sent, params|
        it "says why and keeps the stored product, for #{sent}" do
          put price_lockers_path, params: params

          expect(response).to redirect_to(lockers_path)
          expect(flash[:alert]).to eq("That is not a Shopify product link. The locker product was not changed.")
          expect(LockerOption.locker_product_link).to eq("gid://shopify/Product/12345")
          expect(Rails.error).not_to have_received(:report)
        end
      end

      it "says it in French" do
        put price_lockers_path, params: { value: "", locale: "fr" }

        expect(flash[:alert]).to eq("Ce n'est pas un lien de produit Shopify. Le produit des casiers n'a pas changé.")
      end
    end
  end

  describe "LockerSizesController as admin" do
    before { log_in!(admin) }

    it "POST create adds a size and redirects to the productVariants anchor" do
      expect do
        post locker_sizes_path, params: { locker_size: { size: "Large", shopify_gid: "gid://v/1" } }
      end.to change(LockerSize, :count).by(1)
      expect(response).to redirect_to(lockers_path(anchor: "productVariants"))
    end

    it "POST create with invalid data creates nothing and redirects with the reasons" do
      expect do
        post locker_sizes_path, params: { locker_size: { size: "", shopify_gid: "" } }
      end.not_to change(LockerSize, :count)
      expect(response).to redirect_to(lockers_path(anchor: "productVariants"))
      expect(flash[:alert]).to start_with("The locker size could not be saved: ")
      expect(flash[:alert]).to include("Size")
    end

    it "PATCH update changes a size; DELETE destroys it" do
      size = create(:locker_size)
      patch locker_size_path(size), params: { locker_size: { size: "Huge" } }
      expect(response).to redirect_to(lockers_path)
      expect(size.reload.size).to eq("Huge")

      patch locker_size_path(size), params: { locker_size: { size: "" } }
      expect(response).to redirect_to(lockers_path)
      expect(size.reload.size).to eq("Huge")
      expect(flash[:alert]).to include("Size")

      expect { delete locker_size_path(size) }.to change(LockerSize, :count).by(-1)
      expect(response).to redirect_to(lockers_path)
    end

    it "has no show route" do
      get "/locker_sizes/#{create(:locker_size).id}"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "models" do
    it "Locker.available excludes lockers with an active rental and filters by audience" do
      free = create(:locker, audience: "gng")
      taken = create(:locker_rental, :active).locker
      reserved = create(:locker_rental, :await_payment).locker
      expect(Locker.available).to include(free, reserved)
      expect(Locker.available).not_to include(taken)
      expect(Locker.available("gng")).to include(free)
      expect(Locker.available("staff")).not_to include(free)
      expect(Locker.assigned).to contain_exactly(taken)
    end

    it "Locker.available does not load the sizes, which only the callers that render them preload" do
      create_list(:locker, 3)

      lockers = nil
      expect(count_queries { lockers = Locker.available.to_a }).to eq(1)
      expect(lockers.map { |locker| locker.association(:locker_size).loaded? }).to all(be(false))
    end

    it "validates Locker and LockerSize" do
      locker = create(:locker, specifier: "Z-1")
      expect(build(:locker, specifier: "Z-1")).not_to be_valid
      expect(build(:locker, locker_size: nil)).not_to be_valid
      expect(Locker.public_shown).to include(locker)
      expect(build(:locker_size, size: nil)).not_to be_valid
      expect(build(:locker_size, shopify_gid: nil)).not_to be_valid
    end

    it "validates LockerOption names and the product gid format" do
      expect(LockerOption.new(name: "  Foo ").tap(&:valid?).name).to eq("foo")
      expect(LockerOption.new(name: "locker_product_link", value: "bad")).not_to be_valid
      expect(LockerOption.new(name: "locker_product_link", value: "gid://shopify/Product/9")).to be_valid
      LockerOption.lockers_enabled = true
      expect(LockerOption.new(name: "lockers_enabled")).not_to be_valid # taken
    end
  end
end
