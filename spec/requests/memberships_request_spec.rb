# frozen_string_literal: true

require "rails_helper"

# Characterization of memberships: public marketing page, purchase via a Shopify
# draft order (GraphQL stubbed with ShopSpecHelpers::FakeShopifyAdmin), the
# admin extend/revoke actions and the admin tier editor.
RSpec.describe "Memberships (HTTP contract)", type: :request,
  mutant_expression: ["MembershipsController*", "Admin::MembershipsController*"] do
  let(:user) { create(:user, :regular_user) }
  let(:other) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:admin) { create(:user, :admin) }
  let!(:tier) do
    create(:membership_tier, title_en: "1 Semester Membership", title_fr: "Adhesion 1 semestre",
                             duration: 120, internal_price: 25, external_price: 40)
  end

  before do
    block_external_http!
    ActionMailer::Base.deliveries.clear
  end

  # ------------------------------------------------------------------ index

  describe "GET /memberships", mutant_expression: "MembershipsController#index" do
    it "is public (guests included) when the default tiers exist" do
      get memberships_path
      expect(response).to have_http_status(:ok)
    end

    it "renders without the price table on a fresh install with no tiers at all" do
      MembershipTier.delete_all
      get memberships_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<table")
    end

    it "renders without the price table when only one tier exists" do
      get memberships_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<table")
    end

    it "shows the price table when both tiers exist" do
      create(:membership_tier, title_en: "1 Day Membership", duration: 1, internal_price: 5, external_price: 10)
      get memberships_path
      expect(response.body).to include("<table")
    end

    def price_cells
      Nokogiri::HTML(response.body).css("table tbody tr").drop(1).map { |row| row.css("td").map(&:text) }
    end

    it "takes the day and semester columns from the tiers so named, whichever was made first" do
      create(:membership_tier, title_en: "1 Day Membership", duration: 1, internal_price: 5, external_price: 10)
      get memberships_path
      expect(price_cells).to eq([["$5.00", "$25.00"], ["$10.00", "$40.00"]])
    end

    it "renders without the price table when the tiers carry other names, whatever their ids" do
      # ids 1 and 2 are what an early install gave these two tiers
      MembershipTier.delete_all
      create(:membership_tier, id: 1, title_en: "Weekend Membership")
      create(:membership_tier, id: 2, title_en: "Evening Membership")
      get memberships_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<table")
    end

    { "1 Day Membership" => ["1 Day Membership", "Weekend Membership"],
      "1 Semester Membership" => ["Weekend Membership", "1 Semester Membership"] }.each do |named, (first, second)|
      it "renders without the price table when only the #{named} tier has its name" do
        tier.update!(title_en: first)
        create(:membership_tier, title_en: second, duration: 2, internal_price: 5, external_price: 10)
        get memberships_path
        expect(response.body).not_to include("<table")
      end
    end

    it "renders without the price table when the only tier is the day pass" do
      tier.update!(title_en: "1 Day Membership")
      get memberships_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<table")
    end

    it "shows whole-dollar prices with two decimals" do
      create(:membership_tier, title_en: "1 Day Membership", duration: 1, internal_price: 5, external_price: 10)
      get memberships_path
      expect(response.body).to include("<td>$5.00</td>", "<td>$10.00</td>", "<td>$25.00</td>", "<td>$40.00</td>")
    end

    it "shows prices with cents as the amount, without an extra digit" do
      create(:membership_tier, title_en: "1 Day Membership", duration: 1, internal_price: 12.25, external_price: 10.5)
      get memberships_path
      expect(response.body).to include("<td>$12.25</td>", "<td>$10.50</td>")
    end

    it "shows prices in the French currency format in French" do
      create(:membership_tier, title_en: "1 Day Membership", duration: 1, internal_price: 12.25, external_price: 10)
      get memberships_path(locale: "fr")
      expect(response.body).to include("<td>12,25 $</td>", "<td>10,00 $</td>", "<td>25,00 $</td>")
    end

    it "renders for a signed-in user" do
      shop_log_in!(user)
      get memberships_path
      expect(response).to have_http_status(:ok)
    end
  end

  # ------------------------------------------------------ your_memberships

  describe "GET /memberships/your_memberships",
    mutant_expression: %w[
      MembershipsController#your_memberships
      MembershipsController#load_membership_data
      MembershipsController#is_user_cutoff
    ] do
    it "redirects guests to login" do
      get your_memberships_memberships_path
      expect(response).to redirect_to(login_path(back_to: "/memberships/your_memberships"))
    end

    it "lists only the user's PAID memberships; pending/revoked are hidden" do
      paid = create(:membership, user: user, membership_tier: tier, status: "paid")
      pending = create(:membership, user: user, membership_tier: create(:membership_tier, title_en: "Pending Tier"), status: "pending")
      revoked = create(:membership, user: user, membership_tier: create(:membership_tier, title_en: "Revoked Tier"), status: "revoked")
      theirs = create(:membership, user: other, membership_tier: create(:membership_tier, title_en: "Their Tier"), status: "paid")
      shop_log_in!(user)
      get your_memberships_memberships_path
      expect(response).to have_http_status(:ok)
      memberships = controller.instance_variable_get(:@memberships)
      expect(memberships).to contain_exactly(paid)
      expect(memberships).not_to include(pending, revoked, theirs)
    end

    it "marks the user as cut off when an active membership already reaches the cutoff date" do
      create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 3.years.from_now)
      shop_log_in!(user)
      get your_memberships_memberships_path
      expect(controller.instance_variable_get(:@is_user_cutoff)).to be(true)
    end

    it "is not cut off with no active membership" do
      shop_log_in!(user)
      get your_memberships_memberships_path
      expect(controller.instance_variable_get(:@is_user_cutoff)).to be(false)
    end

    { "en" => ["Active Membership", "Active Memberships"], "fr" => ["Adhésion Active", "Adhésions Actives"] }
      .each do |locale, (one, several)|
      it "heads the active memberships in the singular or the plural (#{locale})" do
        create(:membership, user: user, membership_tier: tier)
        shop_log_in!(user)
        heading = lambda do
          get your_memberships_memberships_path(locale: locale)
          Nokogiri::HTML(response.body).at_css(".alert-success h4").text.strip
        end

        expect(heading.call).to eq(one)
        create(:membership, user: user, membership_tier: tier)
        expect(heading.call).to eq(several)
      end
    end

    context "with a membership queued behind the current one" do
      let(:day_tier) do
        create(:membership_tier, title_en: "1 Day Membership", title_fr: "Adhésion 1 jour", duration: 1)
      end

      around { |example| travel_to(Time.zone.local(2026, 12, 19, 12)) { example.run } }

      before do
        # A faculty-style grant ends at 23:59:59 on the term's last day; the pass bought during it starts then.
        term_end = Time.zone.local(2026, 12, 31, 23, 59, 59)
        create(:membership, user: user, membership_tier: tier, start_date: 1.month.ago, end_date: term_end)
        create(:membership, user: user, membership_tier: day_tier, start_date: term_end,
                            end_date: day_tier.end_from(term_end))
        shop_log_in!(user)
      end

      it "says when the queued membership starts and lists it as upcoming, not active" do
        get your_memberships_memberships_path
        page = Nokogiri::HTML(response.body)
        current = page.css(".alert-success p").map { |p| p.text.squish }
        expect(current).to contain_exactly(
          "Type: 1 Semester Expires: December 31, 2026 23:59",
          "Type: 1 Day Starts: December 31, 2026 23:59 Expires: January 01, 2027 23:59"
        )
        badges = page.css("table tbody tr").to_h do |row|
          [row.css("td").first.text.strip, row.css(".badge").text.strip]
        end
        expect(badges).to eq("1 Semester" => "Active", "1 Day" => "Upcoming")
      end

      it "tells a member who is already covered when each membership bought now would start and end" do
        get your_memberships_memberships_path
        page = Nokogiri::HTML(response.body)
        expect(page.text.squish).to include(
          "You already have a membership until January 01, 2027 23:59. A membership bought now starts then."
        )
        periods = page.css(".card").to_h do |card|
          [card.css(".card-title").text.strip, card.css(".card-text").text.squish]
        end
        expect(periods).to eq("1 Semester Membership" => "From January 01, 2027 23:59 to May 01, 2027 23:59",
                              "1 Day Membership" => "From January 01, 2027 23:59 to January 02, 2027 23:59")
      end

      it "gives the dates in French on a French page" do
        get your_memberships_memberships_path(locale: "fr")
        page = Nokogiri::HTML(response.body)
        expect(page.css(".alert-success p").map { |p| p.text.squish }).to include(
          "Type : 1 jour Commence le : 31 décembre 2026 à 23:59 " \
          "Expire le : 01 janvier 2027 à 23:59"
        )
        periods = page.css(".card-text").map { |text| text.text.squish }
        expect(periods).to include("Du 01 janvier 2027 à 23:59 au 02 janvier 2027 à 23:59")
      end
    end

    it "offers each tier in a purchase form that posts the tier chosen" do
      shop_log_in!(user)
      get your_memberships_memberships_path
      expect(Nokogiri::HTML(response.body).css("input[name='membership[membership_tier_id]']").map { |i| i["value"] })
        .to include(tier.id.to_s)
    end

    it "lists the newest purchase first, and only a running membership as active" do
      older = create(:membership_tier, title_en: "Older Purchase Tier")
      create(:membership, user: user, membership_tier: older, created_at: 2.years.ago,
                          start_date: 2.years.ago, end_date: 1.year.ago)
      create(:membership, user: user, membership_tier: tier, created_at: 1.day.ago)
      shop_log_in!(user)
      get your_memberships_memberships_path
      page = Nokogiri::HTML(response.body)
      expect(page.css("table tbody tr td:first-child").map { |cell| cell.text.strip })
        .to eq(["1 Semester", "Older Purchase Tier"])
      expect(page.css(".alert-success p").map { |p| p.text.squish }.grep(/Older/)).to be_empty
    end

    describe "the purchase limit",
      mutant_expression: %w[
        MembershipsController#is_user_cutoff
        MembershipsController#load_membership_data
        MembershipsController#your_memberships
      ] do
      # The limit is the first end of term (30 April, 31 August or 31 December) on or after the day one year from
      # today. A member whose membership already reaches it cannot buy another.
      {
        "2027-01-10" => ["2028-04-30", "2028-04-29"],
        "2027-04-30" => ["2028-04-30", "2028-04-29"],
        "2027-05-10" => ["2028-08-31", "2028-08-30"],
        "2027-09-10" => ["2028-12-31", "2028-12-30"],
        "2027-05-01" => ["2028-08-31", "2028-08-30"],
        "2027-08-31" => ["2028-08-31", "2028-08-30"],
        "2027-09-01" => ["2028-12-31", "2028-12-30"],
        "2027-12-31" => ["2028-12-31", "2028-12-30"],
        "2027-01-01" => ["2028-04-30", "2028-04-29"],
        "2028-02-29" => ["2029-04-30", "2029-04-29"]
      }.each do |today, (reaching, short_of)|
        it "cuts off a member bought through #{reaching} on #{today}, but not through #{short_of}" do
          travel_to(Time.zone.parse("#{today} 12:00")) do
            membership = create(:membership, user: user, membership_tier: tier,
                                             end_date: Time.zone.parse("#{short_of} 12:00"))
            shop_log_in!(user)
            button = lambda do
              get your_memberships_memberships_path
              Nokogiri::HTML(response.body).at_css("input[type=submit][disabled], button[disabled]")
            end

            expect(button.call).to be_nil
            membership.update!(end_date: Time.zone.parse("#{reaching} 12:00"))
            expect(button.call).to be_present
          end
        end
      end

      # Days are Ottawa's: late on the evening before is still the day before, though the date has changed in UTC.
      {
        "2027-01-10" => "2028-04-29 23:30",
        "2027-05-10" => "2028-08-30 23:30",
        "2027-09-10" => "2028-12-30 23:30"
      }.each do |today, evening_before|
        it "lets a member whose membership ends on #{evening_before} buy on #{today}" do
          travel_to(Time.zone.parse("#{today} 12:00")) do
            create(:membership, user: user, membership_tier: tier, end_date: Time.zone.parse(evening_before))
            shop_log_in!(user)
            get your_memberships_memberships_path
            expect(controller.instance_variable_get(:@is_user_cutoff)).to be(false)
          end
        end
      end
    end

    it "gives no start dates to a member who is not covered" do
      shop_log_in!(user)
      get your_memberships_memberships_path
      page = Nokogiri::HTML(response.body)
      expect(page.text).not_to include("A membership bought now starts")
      expect(page.css(".card-text")).to be_empty
    end
  end

  # ------------------------------------------------------------------ purchase

  describe "POST /memberships",
    mutant_expression: %w[
      MembershipsController#create
      MembershipsController#purchase_refusal
      MembershipsController#start_purchase
      MembershipsController#membership_params
      MembershipsController#is_user_cutoff
    ] do
    it "redirects guests to login without creating anything" do
      expect { post memberships_path, params: { membership: { membership_tier_id: tier.id } } }
        .not_to change(Membership, :count)
      expect(response).to redirect_to(login_path)
    end

    context "signed in" do
      let!(:admin_client) { stub_shopify_admin! }
      before { shop_log_in!(user) }

      it "creates a pending membership without dates, a Shopify draft order, and redirects to its invoice URL" do
        freeze = Time.utc(2026, 3, 1, 12)
        travel_to(freeze) do
          expect { post memberships_path, params: { membership: { membership_tier_id: tier.id } } }
            .to change(Membership, :count).by(1)
        end
        expect(response).to have_http_status(:found)
        expect(response.location).to eq("https://shop.example.test/invoices/abc")

        m = Membership.last
        expect(m.user).to eq(user)
        expect(m.status).to eq("pending")
        expect([m.start_date, m.end_date]).to eq([nil, nil])
        expect(m.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")

        create_call = admin_client.calls.find { |c| c[:query].include?("draftOrderCreate") }
        input = create_call[:variables][:input]
        expect(input[:tags]).to eq(["makerepo_test_membership", "membership:#{m.id}"])
        expect(input[:lineItems]).to eq([{ originalUnitPriceWithCurrency: { amount: "40.0", currencyCode: "CAD" },
                                           quantity: 1, title: "1 Semester Membership" }])
        expect(input[:metafields]).to eq([{ namespace: "makerepo", key: "membership_db_reference",
                                            value: m.id.to_s, type: "number_integer" }])
      end

      it "charges the internal price to internal identities" do
        user.update_column(:identity, User::INTERNAL_IDENTITIES.first)
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        create_call = admin_client.calls.find { |c| c[:query].include?("draftOrderCreate") }
        expect(create_call[:variables][:input][:lineItems].first[:originalUnitPriceWithCurrency]).to eq(amount: "25.0", currencyCode: "CAD")
      end

      it "starts a purchased membership when it is paid, after the previous active one ends" do
        prior_end = 10.days.from_now.change(usec: 0)
        create(:membership, user: user, membership_tier: tier, status: "paid", end_date: prior_end)
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        m = Membership.order(:id).last
        expect(m.start_date).to be_nil
        m.mark_paid_if_pending
        expect(m.reload.start_date).to be_within(1.second).of(prior_end)
        expect(m.end_date).to be_within(1.second).of(prior_end + 120.days)
      end

      it "when Shopify fails: keeps the pending row without a draft and redirects to the user's memberships with an alert" do
        admin_client.user_errors = [{ "message" => "boom" }]
        expect { post memberships_path, params: { membership: { membership_tier_id: tier.id } } }
          .to change { user.memberships.pending.count }.by(1)
        expect(user.memberships.pending.last.shopify_draft_order_id).to be_nil
        expect(response).to redirect_to(your_memberships_memberships_path)
        expect(flash[:alert]).to include("could not be set up because the payment page could not be created", "quote reference")
      end

      it "refuses a payment page address that is not https, keeps the pending row and shows the failure" do
        admin_client.invoice_url = "http://shop.example.test/invoices/abc"
        expect { post memberships_path, params: { membership: { membership_tier_id: tier.id } } }
          .to change { user.memberships.pending.count }.by(1)
        expect(response).to redirect_to(your_memberships_memberships_path)
        expect(flash[:alert]).to include("could not be set up because the payment page could not be created")
      end

      it "a second purchase of the same tier reuses the pending membership and its draft order" do
        2.times { post memberships_path, params: { membership: { membership_tier_id: tier.id } } }
        expect(user.memberships.count).to eq(1)
        expect(response.location).to eq("https://shop.example.test/invoices/abc")
        expect(admin_client.calls.count { |c| c[:query].include?("draftOrderCreate") }).to eq(1)
      end

      it "retries the draft order for the pending membership after a Shopify failure, without a second row" do
        admin_client.user_errors = [{ "message" => "boom" }]
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        admin_client.user_errors = []
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        expect(user.memberships.count).to eq(1)
        expect(user.memberships.first.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
        expect(response.location).to eq("https://shop.example.test/invoices/abc")
      end

      it "keeps one pending membership per tier and per user" do
        other_tier = create(:membership_tier, title_en: "1 Day Membership", duration: 1, internal_price: 5, external_price: 10)
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        post memberships_path, params: { membership: { membership_tier_id: other_tier.id } }
        expect(user.memberships.pending.pluck(:membership_tier_id)).to contain_exactly(tier.id, other_tier.id)
        expect(other.memberships.count).to eq(0)
      end

      it "gives a reused pending membership a draft order at today's price" do
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        tier.update!(internal_price: 30, external_price: 55)
        admin_client.draft_id = "gid://shopify/DraftOrder/9002"
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        expect(user.memberships.count).to eq(1)
        expect(user.memberships.first.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9002")
        expect(admin_client.deleted_ids).to eq(["gid://shopify/DraftOrder/9001"])
      end

      it "gives a pending membership whose draft order no longer exists a new draft order, on the same membership" do
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        membership = user.memberships.sole
        admin_client.missing_ids << membership.shopify_draft_order_id
        admin_client.draft_id = "gid://shopify/DraftOrder/9002"
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        expect(user.memberships.sole).to eq(membership)
        expect(membership.reload).to be_pending
        expect(membership.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9002")
        expect(response.location).to eq("https://shop.example.test/invoices/abc")
      end

      it "a faculty tier creates no membership, makes no Shopify call and redirects home with a notice" do
        faculty = create(:membership_tier, title_en: "Faculty Membership", duration: 365)
        expect { post memberships_path, params: { membership: { membership_tier_id: faculty.id } } }
          .not_to change(Membership, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Money can buy a lot of things, but not this one.")
        expect(admin_client.calls).to be_empty
      end

      it "refuses hidden tiers (no row, no Shopify call)" do
        hidden = create(:membership_tier, title_en: "Hidden Tier", hidden: true, duration: 30)
        # purchase rejects MembershipTier#hidden tiers (Custom/Faculty are hidden)
        expect { post memberships_path, params: { membership: { membership_tier_id: hidden.id } } }
          .not_to change(Membership, :count)
        expect(response).to redirect_to(memberships_path)
        expect(flash[:alert]).to eq("This membership is not available for purchase.")
        expect(admin_client.calls).to be_empty
      end

      it "unknown tier id: no row, redirects to the user's memberships with an alert" do
        expect { post memberships_path, params: { membership: { membership_tier_id: 999_999 } } }
          .not_to change(Membership, :count)
        expect(response).to redirect_to(your_memberships_memberships_path)
        expect(flash[:alert]).to eq("The membership was not created. Membership tier must exist")
      end

      it "refuses a purchase that names no tier" do
        expect { post memberships_path, params: { membership: { quantity: 1 } } }.not_to change(Membership, :count)
        expect(response).to redirect_to(your_memberships_memberships_path)
        expect(flash[:alert]).to eq("The membership was not created. Membership tier must exist")
      end

      it "reports a failure of the payment page with the reference the member is given" do
        reports = []
        subscriber = Class.new { define_method(:report) { |_error, **kwargs| reports << kwargs } }.new
        Rails.error.subscribe(subscriber)
        admin_client.user_errors = [{ "message" => "boom" }]
        post memberships_path, params: { membership: { membership_tier_id: tier.id } }
        report = reports.find { |r| r[:context][:source] == "memberships#create" }
        expect(flash[:alert]).to include(report[:context][:reference])
      ensure
        Rails.error.unsubscribe(subscriber)
      end

      it "missing membership param redirects to root with the ParameterMissing message" do
        post memberships_path, params: {}
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to include("membership")
      end

      it "refuses a purchase when the user is cut off (active membership ends >= 1y ahead)" do
        create(:membership, user: user, membership_tier: tier, status: "paid", end_date: 3.years.from_now)
        expect { post memberships_path, params: { membership: { membership_tier_id: tier.id } } }
          .not_to change(Membership, :count)
        expect(response).to redirect_to(your_memberships_memberships_path)
        expect(flash[:alert]).to eq(I18n.t("memberships.purchase.purchase.cutoff_tooltip"))
        expect(admin_client.calls).to be_empty
      end
    end
  end

  # ------------------------------------------------------ admin extend / revoke

  describe "POST /memberships/admin_create_membership",
    mutant_expression: %w[
      MembershipsController#admin_create_membership
      MembershipsController#grant_custom_membership
    ] do
    let!(:custom) { create(:membership_tier, title_en: "Custom Membership", duration: 1) }
    let(:params) { { user_id: other.id, extend_days: 5 } }

    it "sends guests to login" do
      post admin_create_membership_memberships_path, params: params
      expect(response).to redirect_to(login_path)
    end

    it "sends regular users and staff home with the no-access message and creates nothing" do
      [user, staff].each do |u|
        get logout_path
        shop_log_in!(u)
        expect { post admin_create_membership_memberships_path, params: params }.not_to change(Membership, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
      end
    end

    context "as admin" do
      before { shop_log_in!(admin) }

      it "adds a paid Custom Membership of N days starting now when the user has none" do
        freeze = Time.utc(2026, 3, 1, 12)
        travel_to(freeze) do
          expect { post admin_create_membership_memberships_path, params: params }
            .to change { other.memberships.count }.by(1)
        end
        expect(response).to redirect_to(memberships_path)
        expect(flash[:notice]).to eq("Custom membership added for 5 days.")
        expect(flash[:alert]).to be_nil
        expect(other.admin_changes.sole.actor).to eq(admin)
        m = other.memberships.last
        expect(m.status).to eq("paid")
        expect(m.membership_tier).to eq(custom)
        expect(m.start_date).to eq(freeze)
        expect(m.end_date).to eq(freeze + 5.days)
      end

      it "stacks after the user's latest active membership" do
        base_end = 20.days.from_now.change(usec: 0)
        create(:membership, user: other, membership_tier: tier, status: "paid", end_date: base_end)
        post admin_create_membership_memberships_path, params: params
        m = other.memberships.order(:id).last
        expect(m.start_date).to be_within(1.second).of(base_end)
        expect(m.end_date).to be_within(1.second).of(base_end + 5.days)
      end

      it "refuses the same grant submitted again within a minute, so a double submit adds one membership" do
        freeze = Time.utc(2026, 3, 1, 12)
        travel_to(freeze) { post admin_create_membership_memberships_path, params: params }
        travel_to(freeze + 30.seconds) do
          expect { post admin_create_membership_memberships_path, params: params }.not_to change(Membership, :count)
        end
        expect(flash[:alert]).to eq("The same custom membership was just added for this member.")
        expect(other.memberships.count).to eq(1)
      end

      it "adds the same grant again after a minute, and a different length at once" do
        freeze = Time.utc(2026, 3, 1, 12)
        travel_to(freeze) { post admin_create_membership_memberships_path, params: params }
        travel_to(freeze + 10.seconds) do
          post admin_create_membership_memberships_path, params: params.merge(extend_days: 7)
        end
        travel_to(freeze + 61.seconds) { post admin_create_membership_memberships_path, params: params }
        expect(other.memberships.count).to eq(3)
      end

      it "does not treat another member's recent grant as a duplicate" do
        post admin_create_membership_memberships_path, params: params
        expect { post admin_create_membership_memberships_path, params: { user_id: user.id, extend_days: 5 } }
          .to change { user.memberships.count }.by(1)
      end

      it "rejects zero/blank/negative days with an alert" do
        ["0", "", "-3", "abc"].each do |days|
          expect { post admin_create_membership_memberships_path, params: { user_id: other.id, extend_days: days } }
            .not_to change(Membership, :count)
          expect(flash[:alert]).to eq("Please enter a valid number of days.")
        end
      end

      it "asks for a number of days when none is sent" do
        expect { post admin_create_membership_memberships_path, params: { user_id: other.id } }
          .not_to change(Membership, :count)
        expect(flash[:alert]).to eq("Please enter a valid number of days.")
      end

      it "redirects back to the referer when given one" do
        post admin_create_membership_memberships_path, params: params, headers: { "HTTP_REFERER" => "http://www.example.com/admin/users" }
        expect(response).to redirect_to("http://www.example.com/admin/users")
      end

      it "404s for an unknown user" do
        post admin_create_membership_memberships_path, params: { user_id: 0, extend_days: 2 }
        expect(response).to have_http_status(:not_found)
      end

      it "404s when the 'Custom Membership' tier does not exist" do
        custom.destroy
        expect { post admin_create_membership_memberships_path, params: params }.not_to change(Membership, :count)
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe "PATCH /memberships/:id/revoke", mutant_expression: "MembershipsController#revoke" do
    let!(:membership) { create(:membership, user: other, membership_tier: tier, status: "paid") }

    it "sends guests to login and leaves the membership alone" do
      patch revoke_membership_path(membership)
      expect(response).to redirect_to(login_path)
      expect(membership.reload.status).to eq("paid")
    end

    # revoke is admin-only, refused like admin_create_membership
    it "sends a regular user (even a non-owner) home and leaves the membership alone" do
      shop_log_in!(user)
      patch revoke_membership_path(membership)
      expect(response).to redirect_to(root_path)
      expect(membership.reload.status).to eq("paid")
      expect(other.memberships.active).not_to be_empty
    end

    it "sends the membership's own owner home" do
      shop_log_in!(other)
      patch revoke_membership_path(membership)
      expect(response).to redirect_to(root_path)
      expect(membership.reload.status).to eq("paid")
    end

    it "sends staff home" do
      shop_log_in!(staff)
      patch revoke_membership_path(membership)
      expect(response).to redirect_to(root_path)
      expect(membership.reload.status).to eq("paid")
    end

    %w[pending failed expired revoked].each do |status|
      it "refuses an admin revoking a #{status} membership, with a message, and changes nothing" do
        unpaid = create(:membership, user: other, membership_tier: tier, status: status)
        shop_log_in!(admin)
        expect { patch revoke_membership_path(unpaid) }.not_to(change { unpaid.reload.attributes })
        expect(flash[:alert]).to eq("This membership is #{status}, not paid, so it cannot be revoked.")
        expect(flash[:notice]).to be_nil
      end
    end

    it "lets an admin revoke, redirecting back to the referer" do
      shop_log_in!(admin)
      patch revoke_membership_path(membership), headers: { "HTTP_REFERER" => "http://www.example.com/admin/users/1" }
      expect(response).to redirect_to("http://www.example.com/admin/users/1")
      expect(flash[:notice]).to eq("Membership revoked successfully.")
      expect(membership.reload.status).to eq("revoked")
      expect(other.admin_changes.sole.actor).to eq(admin)
      expect(other.memberships.active).to be_empty
    end

    it "falls back to the memberships page without a referer" do
      shop_log_in!(admin)
      patch revoke_membership_path(membership)
      expect(response).to redirect_to(memberships_path)
    end

    it "goes back to the referer, or the memberships page, after a refusal" do
      pending = create(:membership, user: other, membership_tier: tier, status: "pending")
      shop_log_in!(admin)
      patch revoke_membership_path(pending)
      expect(response).to redirect_to(memberships_path)
      patch revoke_membership_path(pending), headers: { "HTTP_REFERER" => "http://www.example.com/admin/users/1" }
      expect(response).to redirect_to("http://www.example.com/admin/users/1")
    end

    it "404s for an unknown id" do
      shop_log_in!(admin)
      patch revoke_membership_path(id: 0)
      expect(response).to have_http_status(:not_found)
    end
  end

  # -------------------------------------------------------- admin tier editor

  describe "Admin::MembershipsController",
    mutant_expression: ["Admin::MembershipsController#index", "Admin::MembershipsController#update"] do
    it "redirects guests to login and non-admins (user, staff) to root" do
      get admin_memberships_path
      expect(response).to have_http_status(:found)
      expect(response.location).to include("/")
      [user, staff].each do |u|
        get logout_path
        shop_log_in!(u)
        get admin_memberships_path
        expect(response).to redirect_to("/")
        patch admin_membership_path(tier), params: { membership_tier: { internal_price: 0 } }
        expect(response).to redirect_to("/")
        expect(tier.reload.internal_price).to eq(25)
      end
    end

    context "as admin" do
      before { shop_log_in!(admin) }

      it "lists tiers ordered by id" do
        second = create(:membership_tier, title_en: "Zed Tier")
        get admin_memberships_path
        expect(response).to have_http_status(:ok)
        expect(response.body.index("1 Semester Membership")).to be < response.body.index("Zed Tier")
        expect(second).to be_persisted
      end

      it "updates a tier and flashes a notice" do
        patch admin_membership_path(tier), params: { membership_tier: {
          title_en: "Renamed", title_fr: "Renomme", internal_price: 10, external_price: 20, duration: 90, hidden: true
        } }
        expect(response).to redirect_to(admin_memberships_path)
        expect(flash[:notice]).to eq("Membership tier updated successfully.")
        tier.reload
        expect([tier.title_en, tier.title_fr, tier.internal_price, tier.external_price, tier.duration, tier.hidden])
          .to eq(["Renamed", "Renomme", 10, 20, 90, true])
      end

      it "flashes the validation errors and keeps the tier on invalid input" do
        patch admin_membership_path(tier), params: { membership_tier: { title_en: "", duration: 0, internal_price: -1 } }
        expect(response).to redirect_to(admin_memberships_path)
        expect(flash[:alert]).to include("Title en This field is required.")
        expect(flash[:alert]).to include("Duration must be greater than 0")
        expect(flash[:alert]).to include("Internal price must be greater than or equal to 0")
        expect(tier.reload.title_en).to eq("1 Semester Membership")
      end

      it "404s for an unknown tier" do
        patch admin_membership_path(0), params: { membership_tier: { title_en: "x" } }
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
