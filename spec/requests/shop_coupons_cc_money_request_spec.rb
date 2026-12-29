# frozen_string_literal: true

require "rails_helper"

# Characterization of the cc-points economy outside checkout:
# * CouponCode claims through DiscountCodesController (cc points -> coupon),
# * CouponCodesController (admin CRUD),
# * CcMoneysController (wallet page, link/redeem a mailed cc token).
# Auth is the custom session driven by a real login POST. No external HTTP.
RSpec.describe "Shop coupons and cc money (HTTP contract)",
  type: :request,
  mutant_expression: ["DiscountCodesController*", "CouponCodesController*", "CcMoneysController*"] do
  let(:user) { create(:user, :regular_user) }
  let(:other) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:admin) { create(:user, :admin) }

  before do
    block_external_http!
    ActionMailer::Base.deliveries.clear
  end

  # =================================================== discount codes (claim)

  describe "DiscountCodesController", mutant_expression: "DiscountCodesController*" do
    describe "auth gates",
      mutant_expression: [
        "DiscountCodesController#index",
        "DiscountCodesController#new",
        "DiscountCodesController#create",
      ] do
      it "redirects guests to login on index/new/create" do
        get discount_codes_path
        expect(response).to redirect_to(login_path(back_to: "/discount_codes"))
        get new_discount_code_path
        expect(response).to redirect_to(login_path(back_to: "/discount_codes/new"))
        post discount_codes_path, params: { dollar_cost: 5 }
        expect(response).to redirect_to(login_path)
        expect(CouponCode.count).to eq(0)
      end
    end

    describe "GET /discount_codes", mutant_expression: "DiscountCodesController#index" do
      it "lists only the coupons the user has claimed" do
        create(:coupon_code, :claimed, user: user, code: "MINE-123", dollar_cost: 5)
        create(:coupon_code, :claimed, user: other, code: "THEIRS-456", dollar_cost: 10)
        create(:coupon_code, :unclaimed, code: "FREE-789", dollar_cost: 15)
        shop_log_in!(user)
        get discount_codes_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("MINE-123")
        expect(response.body).not_to include("THEIRS-456")
        expect(response.body).not_to include("FREE-789")
      end

      it "shows the empty state when the user has none" do
        shop_log_in!(user)
        get discount_codes_path
        expect(response.body).to include("You don&#39;t have any coupons.")
      end

      it "gives staff and admin the same own-codes-only view" do
        create(:coupon_code, :claimed, user: other, code: "THEIRS-456")
        [staff, admin].each do |u|
          get logout_path
          shop_log_in!(u)
          get discount_codes_path
          expect(response).to have_http_status(:ok)
          expect(response.body).not_to include("THEIRS-456")
        end
      end
    end

    describe "GET /discount_codes/new", mutant_expression: "DiscountCodesController#new" do
      it "offers one card per distinct unclaimed (dollar, cc) pair; claimed ones are hidden" do
        create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 50)
        create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 50)
        create(:coupon_code, :unclaimed, dollar_cost: 10, cc_cost: 90)
        create(:coupon_code, :claimed, user: other, dollar_cost: 99, cc_cost: 1)
        shop_log_in!(user)
        get new_discount_code_path
        expect(response).to have_http_status(:ok)
        expect(response.body.scan("Buy the coupon for").size).to eq(2)
        expect(response.body).to include("$5 off our MakerStore")
        expect(response.body).to include("$10 off our MakerStore")
        expect(response.body).not_to include("$99 off")
      end

      it "keeps each coupon's price and Redeem button outside its title heading" do
        create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 50)
        shop_log_in!(user)
        get new_discount_code_path
        card = Nokogiri::HTML5(response.body).at_css(".card-body")
        expect(card.at_css("h5.card-title").text.strip).to eq("$5 off our MakerStore")
        expect(card.css("h5.card-title p, h5.card-title form")).to be_empty
      end

      it "is written in French when the locale is fr" do
        create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 50)
        shop_log_in!(user)
        get new_discount_code_path(locale: "fr")
        expect(response.body).to include("Échangez vos CC!", "Prix du coupon: 50 CC")
        expect(response.body).not_to include("Coupon price")
      end

      it "shows the sold-out message when nothing is unclaimed" do
        shop_log_in!(user)
        get new_discount_code_path
        expect(response.body).to include("there are no coupons available right now")
      end
    end

    describe "POST /discount_codes", mutant_expression: "DiscountCodesController#create" do
      before { shop_log_in!(user) }

      it "spends cc points, claims the first unclaimed coupon of that dollar value" do
        credit_cc!(user, 100)
        first = create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 40)
        create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 40)

        expect { post discount_codes_path, params: { dollar_cost: 5, cc_cost: 40 } }
          .to change(CcMoney, :count).by(1)

        expect(response).to redirect_to(discount_codes_path)
        expect(flash[:notice]).to eq("Discount Code created")
        expect(first.reload.user_id).to eq(user.id)
        expect(CouponCode.unclaimed.count).to eq(1)
        payment = user.cc_moneys.order(:id).last
        expect(payment.cc).to eq(-40)
        expect(payment.order_id).to be_nil
        expect(user.reload.get_total_cc).to eq(60)
      end

      it "allows an exact-balance purchase" do
        credit_cc!(user, 40)
        create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 40)
        post discount_codes_path, params: { dollar_cost: 5, cc_cost: 40 }
        expect(flash[:notice]).to eq("Discount Code created")
        expect(user.reload.get_total_cc).to eq(0)
      end

      it "rejects with an alert when the wallet is short; nothing changes" do
        credit_cc!(user, 39)
        coupon = create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 40)
        expect { post discount_codes_path, params: { dollar_cost: 5, cc_cost: 40 } }.not_to change(CcMoney, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("Not enough CCs.")
        expect(coupon.reload.user_id).to be_nil
      end

      it "says so in French when the locale is fr" do
        credit_cc!(user, 39)
        create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 40)
        post discount_codes_path, params: { dollar_cost: 5, cc_cost: 40, locale: "fr" }
        expect(flash[:alert]).to eq("Pas assez de CC.")
      end

      it "a refusal is decided on the ledger balance, not the stale cache, and writes nothing" do
        CcMoney.create!(user: user, cc: 39)
        user.update_column(:wallet, 1000)
        create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 40)
        post discount_codes_path, params: { dollar_cost: 5, cc_cost: 40 }
        expect(flash[:alert]).to eq("Not enough CCs.")
        expect(user.reload.wallet).to eq(1000)
      end

      it "does not touch coupons already claimed by someone else (same dollar value)" do
        credit_cc!(user, 100)
        taken = create(:coupon_code, :claimed, user: other, dollar_cost: 5, cc_cost: 10)
        expect { post discount_codes_path, params: { dollar_cost: 5, cc_cost: 10 } }.not_to change(CcMoney, :count)
        # redirect back to the offers with the alert
        expect(response).to redirect_to(new_discount_code_path)
        expect(flash[:alert]).to eq("Can not find coupon for $5 off")
        expect(taken.reload.user_id).to eq(other.id)
      end

      it "answers the 'Can not find coupon' alert and redirects to the offers on an unknown dollar value" do
        credit_cc!(user, 100)
        # the filter returns after its redirect
        expect { post discount_codes_path, params: { dollar_cost: 777, cc_cost: 40 } }.not_to change(CcMoney, :count)
        expect(response).to redirect_to(new_discount_code_path)
        expect(flash[:alert]).to eq("Can not find coupon for $777 off")
      end

      it "a claim whose save fails changes nothing and answers the 'not created properly' alert (no 500)" do
        credit_cc!(user, 100)
        coupon = create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 40)
        allow_any_instance_of(CouponCode).to receive(:update!).and_raise(ActiveRecord::RecordInvalid.new(coupon))
        expect { post discount_codes_path, params: { dollar_cost: 5, cc_cost: 40 } }.not_to change(CcMoney, :count)
        expect(response).to redirect_to(discount_codes_path)
        expect(flash[:alert]).to eq("Discount Code not created properly!")
        expect(coupon.reload.user_id).to be_nil
        expect(user.reload.get_total_cc).to eq(100)
      end

      it "a debit that is not saved changes nothing and answers the same alert" do
        credit_cc!(user, 100)
        coupon = create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 40)
        allow(CcMoney).to receive(:create!).and_raise(ActiveRecord::RecordNotSaved, "simulated")
        post discount_codes_path, params: { dollar_cost: 5, cc_cost: 40 }
        expect(response).to redirect_to(discount_codes_path)
        expect(flash[:alert]).to eq("Discount Code not created properly!")
        expect(coupon.reload.user_id).to be_nil
        expect(user.cc_moneys.where("cc < 0")).to be_empty
      end

      it "charges the price the user confirmed: two $10 coupons at 500 and 1000 CC, picking 500 charges 500" do
        credit_cc!(user, 2000)
        pricey = create(:coupon_code, :unclaimed, dollar_cost: 10, cc_cost: 1000) # lower id
        cheap = create(:coupon_code, :unclaimed, dollar_cost: 10, cc_cost: 500)
        post discount_codes_path, params: { dollar_cost: 10, cc_cost: 500 }
        expect(flash[:notice]).to eq("Discount Code created")
        expect(cheap.reload.user_id).to eq(user.id)
        expect(pricey.reload.user_id).to be_nil
        expect(user.cc_moneys.where("cc < 0").pluck(:cc)).to eq([-500])
        expect(user.reload.get_total_cc).to eq(1500)
      end

      it "refuses a post without the confirmed price (no other-priced coupon is picked)" do
        credit_cc!(user, 2000)
        coupon = create(:coupon_code, :unclaimed, dollar_cost: 10, cc_cost: 1000)
        expect { post discount_codes_path, params: { dollar_cost: 10 } }.not_to change(CcMoney, :count)
        expect(response).to redirect_to(new_discount_code_path)
        expect(coupon.reload.user_id).to be_nil
      end

      it "the offers page posts both the dollar value and the price of each offer" do
        create(:coupon_code, :unclaimed, dollar_cost: 10, cc_cost: 500)
        create(:coupon_code, :unclaimed, dollar_cost: 10, cc_cost: 1000)
        get new_discount_code_path
        expect(response.body).to include(discount_codes_path(dollar_cost: 10, cc_cost: 500).gsub("&", "&amp;"))
        expect(response.body).to include(discount_codes_path(dollar_cost: 10, cc_cost: 1000).gsub("&", "&amp;"))
      end

      it "a negative price reaching the claim (defence in depth: validated and DB-checked) answers 'not created properly'" do
        credit_cc!(user, 100)
        coupon = create(:coupon_code, :unclaimed, dollar_cost: 5, cc_cost: 10)
        allow_any_instance_of(CouponCode).to receive(:cc_cost).and_return(-10)
        post discount_codes_path, params: { dollar_cost: 5, cc_cost: 10 }
        expect(response).to redirect_to(discount_codes_path)
        expect(flash[:alert]).to eq("Discount Code not created properly!")
        expect(coupon.reload.user_id).to be_nil
        expect(user.reload.get_total_cc).to eq(100)
      end

      it "is available to staff and admin with the same economics" do
        [staff, admin].each do |u|
          get logout_path
          shop_log_in!(u)
          credit_cc!(u, 50)
          coupon = create(:coupon_code, :unclaimed, dollar_cost: 7, cc_cost: 20)
          post discount_codes_path, params: { dollar_cost: 7, cc_cost: 20 }
          expect(flash[:notice]).to eq("Discount Code created")
          expect(coupon.reload.user_id).to eq(u.id)
          expect(u.reload.get_total_cc).to eq(30)
        end
      end
    end
  end

  # ============================================== coupon codes (admin CRUD)

  describe "CouponCodesController", mutant_expression: "CouponCodesController*" do
    let!(:coupon) { create(:coupon_code, :unclaimed, code: "ABC", dollar_cost: 5, cc_cost: 50) }

    it "redirects guests to login on every action" do
      get coupon_codes_path
      expect(response).to redirect_to(login_path(back_to: "/coupon_codes"))
      post coupon_codes_path, params: { coupon_code: { code: "X", cc_cost: 1, dollar_cost: 1 } }
      expect(response).to redirect_to(login_path)
      delete coupon_code_path(coupon)
      expect(response).to redirect_to(login_path)
      expect(CouponCode.exists?(coupon.id)).to be(true)
    end

    it "sends non-admins (user, staff) home with the no-access message and changes nothing" do
      [user, staff].each do |u|
        get logout_path
        shop_log_in!(u)

        get coupon_codes_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")

        get edit_coupon_code_path(coupon)
        expect(response).to redirect_to(root_path)

        expect { post coupon_codes_path, params: { coupon_code: { code: "X", cc_cost: 1, dollar_cost: 1 } } }
          .not_to change(CouponCode, :count)
        expect(response).to redirect_to(root_path)

        patch coupon_code_path(coupon), params: { coupon_code: { code: "HACK" } }
        expect(response).to redirect_to(root_path)
        expect(coupon.reload.code).to eq("ABC")

        expect { delete coupon_code_path(coupon) }.not_to change(CouponCode, :count)
        expect(response).to redirect_to(root_path)
      end
    end

    context "as admin" do
      before { shop_log_in!(admin) }

      it "lists unclaimed and claimed coupons separately" do
        create(:coupon_code, :claimed, user: other, code: "CLAIMED-1")
        get coupon_codes_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("ABC")
        expect(response.body).to include("CLAIMED-1")
      end

      it "creates a coupon" do
        expect do
          post coupon_codes_path, params: { coupon_code: { code: "NEW-1", cc_cost: 25, dollar_cost: 3 } }
        end.to change(CouponCode, :count).by(1)
        expect(response).to redirect_to(coupon_codes_path)
        expect(flash[:notice]).to eq("Coupon code was successfully created.")
        created = CouponCode.find_by!(code: "NEW-1")
        expect(created.cc_cost).to eq(25)
        expect(created.dollar_cost).to eq(3)
        expect(created.user_id).to be_nil
      end

      it "refuses a negative price on create (422, nothing saved) and on update (422, unchanged)" do
        expect do
          post coupon_codes_path, params: { coupon_code: { code: "NEG", cc_cost: -5, dollar_cost: 3 } }
        end.not_to change(CouponCode, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Cc cost must be a number of CCs (0 or more)")

        patch coupon_code_path(coupon), params: { coupon_code: { cc_cost: -1 } }
        expect(response).to have_http_status(:unprocessable_content)
        expect(coupon.reload.cc_cost).not_to eq(-1)
      end

      it "ignores user_id in mass assignment (not permitted)" do
        post coupon_codes_path, params: { coupon_code: { code: "NEW-2", cc_cost: 1, dollar_cost: 1, user_id: other.id } }
        expect(CouponCode.find_by!(code: "NEW-2").user_id).to be_nil
      end

      it "refuses a coupon without a price" do
        expect { post coupon_codes_path, params: { coupon_code: { code: "" } } }.not_to change(CouponCode, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Cc cost must be a number of CCs (0 or more)")
      end

      it "refuses a code that is already in use (422, nothing saved)" do
        create(:coupon_code, :unclaimed, code: "TAKEN-1")
        expect { post coupon_codes_path, params: { coupon_code: { code: "TAKEN-1", cc_cost: 5, dollar_cost: 3 } } }
          .not_to change(CouponCode, :count)
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "refuses a coupon without a positive dollar value" do
        expect { post coupon_codes_path, params: { coupon_code: { code: "ZERO", cc_cost: 5, dollar_cost: 0 } } }
          .not_to change(CouponCode, :count)
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "refuses a non-numeric price on create with the same message" do
        expect { post coupon_codes_path, params: { coupon_code: { code: "X", cc_cost: "abc", dollar_cost: 3 } } }
          .not_to change(CouponCode, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Cc cost must be a number of CCs (0 or more)")
      end

      it "refuses a fractional price on create with the same message (not truncated to 2)" do
        expect { post coupon_codes_path, params: { coupon_code: { code: "FRAC", cc_cost: "2.9", dollar_cost: 3 } } }
          .not_to change(CouponCode, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Cc cost must be a number of CCs (0 or more)")
      end

      it "renders the admin form again with the error and still creates a priced coupon afterwards" do
        post coupon_codes_path, params: { coupon_code: { code: "X", dollar_cost: 3 } }
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("coupon_code[cc_cost]")
        expect { post coupon_codes_path, params: { coupon_code: { code: "X", dollar_cost: 3, cc_cost: 0 } } }
          .to change(CouponCode, :count).by(1)
      end

      it "renders the edit page" do
        get edit_coupon_code_path(coupon)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("ABC")
      end

      it "updates a coupon" do
        patch coupon_code_path(coupon), params: { coupon_code: { code: "ABC2", cc_cost: 60, dollar_cost: 6 } }
        expect(response).to redirect_to(coupon_codes_path)
        expect(flash[:notice]).to eq("Coupon code was successfully updated.")
        expect(coupon.reload.attributes.slice("code", "cc_cost", "dollar_cost"))
          .to eq({ "code" => "ABC2", "cc_cost" => 60, "dollar_cost" => 6 })
      end

      it "deletes an unclaimed coupon" do
        expect { delete coupon_code_path(coupon) }.to change(CouponCode, :count).by(-1)
        expect(response).to redirect_to(coupon_codes_path)
        expect(flash[:notice]).to eq("Coupon code was successfully deleted.")
      end

      it "refuses to delete a coupon a user already paid for, and says why" do
        claimed = create(:coupon_code, :claimed, user: other)
        expect { delete coupon_code_path(claimed) }.not_to change(CouponCode, :count)
        expect(response).to redirect_to(coupon_codes_path)
        expect(flash[:alert]).to eq("A user has already claimed this coupon with CCs, so it cannot be deleted")
        expect(claimed.reload.user).to eq(other)
      end

      it "404s for an unknown id" do
        get edit_coupon_code_path(999_999_999)
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  # ============================================================= cc moneys

  describe "CcMoneysController", mutant_expression: "CcMoneysController*" do
    let(:verifier) { Rails.application.message_verifier(:cc) }
    let!(:unlinked) { CcMoney.create!(cc: 20, linked: false, purchaser_email: user.email) }
    include ActiveSupport::Testing::TimeHelpers

    let(:token) { unlinked.claim_token }
    let(:legacy_token) { verifier.generate(unlinked.id) }
    let(:no_purchaser_message) { I18n.t("errors.shop.cc_money.not_purchaser") }
    let(:invalid_message) { "This link is not valid. Open the link from your email again, or contact uottawa.makerepo@gmail.com." }

    describe "GET /rewards", mutant_expression: "CcMoneysController#index" do
      it "is public: guests see the explainer and a sign-in prompt, with no balance card" do
        get cc_moneys_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("What Are CEED Credits?")
        expect(response.body).not_to include("Your CC Balance")
        expect(response.body).not_to include(%(href="#{new_discount_code_path}" class="btn btn-primary mt-2"))
        expect(response.body).to include("Ready to Start Earning?")
        expect(response.body).to include(%(href="#{login_path}"))
      end

      it "is written in French when the locale is fr, with no points wording in either language" do
        get cc_moneys_path(locale: "fr")
        expect(response.body).to include("Que sont les Crédits du CGEC?", "Prêt à commencer à gagner?")
        expect(response.body).not_to include("What Are CEED Credits?")
        expect(response.body).not_to match(/points/i)
        get cc_moneys_path(locale: "en")
        expect(response.body).to include("What Are CEED Credits?", "earning CCs can get you discounts at our")
        expect(response.body).not_to match(/points/i)
      end

      it "shows signed-in users their ledger balance (not the stale cache) and last 10 activities, without locking or writing" do
        CcMoney.create!(user: user, cc: 30)
        user.update_column(:wallet, 0)
        shop_log_in!(user)
        sqls = capture_queries(ignore: [], cached: true) { get cc_moneys_path }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Your CC Balance")
        expect(Nokogiri::HTML5(response.body).at_css(".card h2.text-primary").text.strip).to eq("30")
        expect(sqls.grep(/FOR (NO KEY )?UPDATE/)).to be_empty
        expect(sqls.grep(/\AUPDATE "users"/).grep(/wallet/)).to be_empty
        expect(user.reload.wallet).to eq(0) # the cache is not written by a page view
      end

      it "caps the activity list at 10" do
        12.times { |i| CcMoney.create!(user: user, cc: i + 1) }
        shop_log_in!(user)
        get cc_moneys_path
        expect(response).to have_http_status(:ok)
        expect(user.cc_moneys.count).to eq(12)
      end
    end

    describe "the old /cc_moneys address" do
      it "sends bookmarks of the page to /rewards for good" do
        get "/cc_moneys"
        expect(response).to have_http_status(:moved_permanently)
        expect(response).to redirect_to("/rewards")
        get "/rewards"
        expect(response).to have_http_status(:ok)
      end

      it "keeps the query string, so a claim link from an old mail still reaches its confirm page" do
        get "/cc_moneys?from=shopify_invoice"
        expect(response).to redirect_to("/rewards?from=shopify_invoice")
        get "/cc_moneys/link_cc_to_user", params: { token: token }
        expect(response).to redirect_to("/rewards/link_cc_to_user?token=#{CGI.escape(token)}")
      end

      it "keeps an encoded segment encoded in the target" do
        get "/cc_moneys/a%20b"
        expect(response).to have_http_status(:moved_permanently)
        expect(response.headers["Location"]).to end_with("/rewards/a%20b")
      end

      {
        "/cc_moneys/" => "http://www.example.com/rewards",
        "/cc_moneys?" => "http://www.example.com/rewards",
        "/cc_moneys/one/two/" => "http://www.example.com/rewards/one/two",
        "/cc_moneys//one" => "http://www.example.com/rewards/one",
        "/cc_moneys/%C3%A9%3F%23?a=%20b+c&a=d%26e&f" => "http://www.example.com/rewards/%C3%A9%3F%23?a=%20b+c&a=d%26e&f",
        "/cc_moneys?x=%ff&y[]=1&y[z]=2" => "http://www.example.com/rewards?x=%ff&y[]=1&y[z]=2"
      }.each do |old, target|
        it "answers #{old} with a permanent redirect to #{target}" do
          get old

          expect(response).to have_http_status(:moved_permanently)
          expect(response.headers["Location"]).to eq(target)
          expect(response.body).to eq("")
          expect(response.media_type).to eq("text/html")
        end
      end

      it "keeps the scheme, host and port of the request in the target" do
        https!
        host! "rewards.example.test:8443"
        get "/cc_moneys/link_cc_to_user?token=abc"

        expect(response.headers["Location"]).to eq("https://rewards.example.test:8443/rewards/link_cc_to_user?token=abc")
      end

      it "answers a HEAD request the same way" do
        head "/cc_moneys?from=mail"

        expect(response).to have_http_status(:moved_permanently)
        expect(response.headers["Location"]).to eq("http://www.example.com/rewards?from=mail")
      end

      it "passes on a query with letters nobody encoded" do
        get "/cc_moneys", env: { "QUERY_STRING" => "x=\xC3\xA9".b }

        expect(response).to have_http_status(:moved_permanently)
        expect(response.headers["Location"].b).to eq("http://www.example.com/rewards?x=\xC3\xA9".b)
      end

      it "answers a line break in a segment with a redirect or a 404, never an error, and sets no extra header" do
        get "/cc_moneys/x%0d%0aSet-Cookie:%20a=b"
        expect(response.status).to be_in([301, 404])
        expect(response.headers["Location"].to_s).not_to match(/[\r\n]/)
        expect(response.headers["Set-Cookie"].to_s).not_to include("a=b")
      end

      it "names the new path in every route helper" do
        expect([cc_moneys_path, link_cc_to_user_cc_moneys_path, redeem_cc_moneys_path])
          .to eq(["/rewards", "/rewards/link_cc_to_user", "/rewards/redeem"])
      end
    end

    describe "GET /rewards/link_cc_to_user", mutant_expression: "CcMoneysController#link_cc_to_user" do
      it "redirects guests to login with the token preserved in back_to" do
        get link_cc_to_user_cc_moneys_path, params: { token: token }
        expect(response).to have_http_status(:found)
        expect(response.location).to include("/login")
      end

      it "renders the confirmation form for the purchaser, with no email field" do
        shop_log_in!(user)
        get link_cc_to_user_cc_moneys_path, params: { token: token }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Add CCs to your account", "You can only add these CCs once", user.email)
        expect(response.body).to match(%r{<form[^>]*action="#{redeem_cc_moneys_path}"[^>]*method="post"})
        expect(response.body).to include(token)
        expect(response.body).not_to include('type="email"')
      end

      it "renders the confirmation form in French when the locale is fr, with no points wording" do
        shop_log_in!(user)
        get link_cc_to_user_cc_moneys_path, params: { token: token, locale: "fr" }
        expect(response.body).to include("Ajouter des CC à votre compte", 'value="Ajouter les CC"', "Annuler")
        expect(response.body).not_to match(/points/i)
      end

      it "refuses a signed-in user who is not the purchaser" do
        shop_log_in!(other)
        get link_cc_to_user_cc_moneys_path, params: { token: token }
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq(no_purchaser_message)
      end

      it "refuses an expired token" do
        stale = token
        travel_to(CcMoney::CLAIM_TOKEN_LIFETIME.from_now + 1.minute) do
          shop_log_in!(user)
          get link_cc_to_user_cc_moneys_path, params: { token: stale }
        end
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq(invalid_message)
      end

      it "refuses a token superseded by a resend and accepts the newer one" do
        old = token
        unlinked.send_claim_email_to(user.email, by: create(:user, :admin))
        fresh = unlinked.claim_token
        shop_log_in!(user)
        get link_cc_to_user_cc_moneys_path, params: { token: old }
        expect(flash[:alert]).to eq(invalid_message)
        get link_cc_to_user_cc_moneys_path, params: { token: fresh }
        expect(response).to have_http_status(:ok)
      end

      it "still accepts a token issued before claim links carried a generation, for the purchaser of an unresent row" do
        shop_log_in!(user)
        get link_cc_to_user_cc_moneys_path, params: { token: legacy_token }
        expect(response).to have_http_status(:ok)
      end

      it "redirects with the 'already added' alert when the token was used" do
        unlinked.update!(linked: true)
        shop_log_in!(user)
        get link_cc_to_user_cc_moneys_path, params: { token: token }
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq("These CCs have already been added to an account")
      end

      it "redirects with the generic alert for a tampered or missing token" do
        shop_log_in!(user)
        get link_cc_to_user_cc_moneys_path, params: { token: "garbage" }
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq("This link is not valid. Open the link from your email again, or contact uottawa.makerepo@gmail.com.")
        get link_cc_to_user_cc_moneys_path
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq("This link is not valid. Open the link from your email again, or contact uottawa.makerepo@gmail.com.")
      end

      it "redirects with the generic alert for a validly signed token whose cc_money row no longer exists" do
        stale = verifier.generate(999_999_999)
        shop_log_in!(user)
        get link_cc_to_user_cc_moneys_path, params: { token: stale }
        # a missing row gets the same alert as an invalid token instead of a NoMethodError 500
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq("That CC purchase no longer exists. If you think this is a mistake, contact uottawa.makerepo@gmail.com.")
      end
    end

    describe "POST /rewards/redeem", mutant_expression: "CcMoneysController#redeem" do
      it "does not link on a plain GET (the mailed link only opens the confirm page)" do
        shop_log_in!(user)
        get "/rewards/redeem", params: { token: token }
        expect(unlinked.reload.linked).to be(false)
        expect(user.cc_moneys.sum(:cc)).to eq(0)
      end

      it "redirects guests to login and changes nothing" do
        post redeem_cc_moneys_path, params: { token: token }
        expect(response.location).to include("/login")
        expect(unlinked.reload.linked).to be(false)
      end

      it "credits the signed-in purchaser" do
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: token }
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:notice]).to eq("The CCs have been added to #{user.name}")
        expect(unlinked.reload.user_id).to eq(user.id)
        expect(unlinked.linked).to be(true)
        expect(user.cc_moneys.sum(:cc)).to eq(20)
      end

      it "says so in French when the locale is fr" do
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: token, locale: "fr" }
        expect(flash[:notice]).to eq("Les CC ont été ajoutés au compte de #{user.name}")
      end

      it "credits only the signed-in account, whatever email is submitted" do
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: token, user: { email: other.email } }
        expect(unlinked.reload.user_id).to eq(user.id)
        expect(other.cc_moneys.sum(:cc)).to eq(0)
      end

      it "matches the purchase email regardless of letter case" do
        unlinked.update!(purchaser_email: user.email.upcase)
        expect(unlinked.reload.purchaser_email).to eq(user.email)
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: token }
        expect(unlinked.reload.user_id).to eq(user.id)
      end

      it "refuses a signed-in user who is not the purchaser and changes nothing" do
        shop_log_in!(other)
        post redeem_cc_moneys_path, params: { token: token }
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq(no_purchaser_message)
        expect(unlinked.reload.linked).to be(false)
        expect(unlinked.user_id).to be_nil
        expect(other.cc_moneys.sum(:cc)).to eq(0)
      end

      it "refuses a row with no recorded purchaser and changes nothing" do
        unlinked.update!(purchaser_email: nil)
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: token }
        expect(flash[:alert]).to eq(no_purchaser_message)
        expect(unlinked.reload.linked).to be(false)
      end

      it "refuses an expired token and changes nothing" do
        stale = token
        travel_to(CcMoney::CLAIM_TOKEN_LIFETIME.from_now + 1.minute) do
          shop_log_in!(user)
          post redeem_cc_moneys_path, params: { token: stale }
        end
        expect(flash[:alert]).to eq(invalid_message)
        expect(unlinked.reload.linked).to be(false)
      end

      it "refuses a token superseded by a resend and changes nothing" do
        old = token
        unlinked.send_claim_email_to(user.email, by: create(:user, :admin))
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: old }
        expect(flash[:alert]).to eq(invalid_message)
        expect(unlinked.reload.linked).to be(false)
      end

      it "redeems a legacy token for the purchaser of an unresent row" do
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: legacy_token }
        expect(unlinked.reload.user_id).to eq(user.id)
      end

      it "refuses a legacy token once the row was resent" do
        legacy = legacy_token
        unlinked.send_claim_email_to(user.email, by: create(:user, :admin))
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: legacy }
        expect(flash[:alert]).to eq(invalid_message)
        expect(unlinked.reload.linked).to be(false)
      end

      it "is single-use: a second redeem alerts and keeps the first owner" do
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: token }
        post redeem_cc_moneys_path, params: { token: token }
        expect(flash[:alert]).to eq("These CCs have already been added to an account")
        expect(unlinked.reload.user_id).to eq(user.id)
      end

      it "does not take over a row another claim linked after this request read it" do
        shop_log_in!(user)
        stale = CcMoney.find(unlinked.id)
        CcMoney.where(id: unlinked.id).update_all(user_id: other.id, linked: true)
        allow(CcMoney).to receive(:find_by_id).and_return(stale)
        expect { post redeem_cc_moneys_path, params: { token: token } }
          .not_to change { CcMoney.where(user_id: user.id).count }
        expect(flash[:alert]).to eq("These CCs have already been added to an account")
        expect(unlinked.reload.user_id).to eq(other.id)
      end

      it "refuses a link replaced by a resend between loading the row and redeeming, and credits nothing" do
        shop_log_in!(user)
        stale = CcMoney.find(unlinked.id)
        CcMoney.where(id: unlinked.id).update_all(claim_token_generation: 1)
        allow(CcMoney).to receive(:find_by_id).and_return(stale)
        expect { post redeem_cc_moneys_path, params: { token: token } }
          .not_to change { CcMoney.where(user_id: user.id).count }
        expect(flash[:alert]).to eq(invalid_message)
        expect(unlinked.reload.linked).to be(false)
        expect(user.cc_moneys.sum(:cc)).to eq(0)
      end

      it "treats a token that is not a string like an invalid one, on the page and on redeem" do
        shop_log_in!(user)
        get link_cc_to_user_cc_moneys_path, params: { token: { a: 1 } }
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq(invalid_message)
        post redeem_cc_moneys_path, params: { token: ["x"] }
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq(invalid_message)
        expect(unlinked.reload.linked).to be(false)
      end

      it "names the cause in French" do
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: "bad", locale: "fr" }
        expect(flash[:alert]).to start_with("Ce lien n'est pas valide.")
      end

      it "says when the link could not be saved, with the validation messages" do
        shop_log_in!(user)
        allow_any_instance_of(CcMoney).to receive(:update) do |cc|
          cc.errors.add(:base, "Ledger is closed")
          false
        end
        post redeem_cc_moneys_path, params: { token: token }
        expect(flash[:alert]).to eq("The CCs could not be added to that account: Ledger is closed")
        expect(flash[:notice]).to be_nil
      end

      it "redirects with the generic alert for a validly signed token whose cc_money row no longer exists" do
        stale = verifier.generate(999_999_999)
        shop_log_in!(user)
        post redeem_cc_moneys_path, params: { token: stale }
        # same alert as an invalid token instead of a NoMethodError 500
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq("That CC purchase no longer exists. If you think this is a mistake, contact uottawa.makerepo@gmail.com.")
        expect(user.cc_moneys.sum(:cc)).to eq(0)
      end

      it "tampered, garbage or missing token gets the generic alert (no 500)" do
        shop_log_in!(user)
        # redeem used verifier.verify (InvalidSignature 500); verified returns nil, handled like a missing row
        post redeem_cc_moneys_path, params: { token: "bad" }
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq("This link is not valid. Open the link from your email again, or contact uottawa.makerepo@gmail.com.")
        post redeem_cc_moneys_path
        expect(response).to redirect_to(cc_moneys_path)
        expect(flash[:alert]).to eq("This link is not valid. Open the link from your email again, or contact uottawa.makerepo@gmail.com.")
        expect(unlinked.reload.linked).to be(false)
      end
    end
  end
end
