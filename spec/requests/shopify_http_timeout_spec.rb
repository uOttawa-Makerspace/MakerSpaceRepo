# frozen_string_literal: true

require "rails_helper"

# The real ShopifyAPI client runs and only the HTTP endpoint is stubbed (as in shopify_http_contract_spec): a Shopify
# call that times out raises Net::OpenTimeout or Net::ReadTimeout, and each caller treats it as any other network
# failure. The waits themselves are bounded in config/initializers/shopify_http_timeouts.rb.
RSpec.describe "Shopify HTTP timeouts", type: :request,
  mutant_expression: ["Payments::ShopifyAdapter*", "Payments::ShopifyCatalog*", "MembershipsController*"] do
  let(:draft_id) { "gid://shopify/DraftOrder/7001" }

  before { prime_shopify_context! }

  def http_connection
    HTTParty::ConnectionAdapter.call(URI("https://#{shopify_test_config[:shop_name]}.myshopify.com/"), HTTParty::Basement.default_options)
  end

  it "bounds the connect and read waits of the connection every Shopify request uses" do
    expect(http_connection).to have_attributes(open_timeout: 10, read_timeout: 30)
  end

  it "applies the bounds to the connection the Admin client's request is sent over" do
    seen = []
    allow(HTTParty::ConnectionAdapter).to receive(:call).and_wrap_original do |original, *args|
      original.call(*args).tap { |http| seen << [http.open_timeout, http.read_timeout] }
    end
    stub_shopify_graphql("query getDraftOrder", { "draftOrder" => nil })

    Payments::ShopifyAdapter::DraftOrders.fetch_result(draft_id)
    expect(seen).to eq([[10, 30]])
  end

  describe "the Shopify answer never comes" do
    [Net::OpenTimeout, Net::ReadTimeout].each do |timeout|
      context "(#{timeout})" do
        before { stub_request(:post, shopify_graphql_url).to_raise(timeout) }

        it "does not create a draft, and tells the caller" do
          expect { Payments::ShopifyAdapter::DraftOrders.create(variables: { input: {} }) }.to raise_error(timeout)
        end

        it "does not report a draft as deleted, gone or paid" do
          expect { Payments::ShopifyAdapter::DraftRemoval.call(draft_id) }.to raise_error(timeout)
        end

        it "does not read a draft as gone" do
          expect { Payments::ShopifyAdapter::DraftOrders.fetch_or_raise(draft_id) }.to raise_error(timeout)
          expect { Payments::ShopifyAdapter::DraftOrders.fetch_result(draft_id) }.to raise_error(timeout)
        end

        it "does not read a checkout as open or paid" do
          expect { Payments::ShopifyAdapter.new.checkout_status(draft_id) }.to raise_error(timeout)
        end

        it "shows no homepage collections" do
          expect(StaticPagesController.new.send(:cached_makerstore_links)).to eq([])
        end

        it "sends the member back to their memberships with the pending row kept and no draft stored" do
          user = create(:user, :regular_user)
          tier = create(:membership_tier, duration: 120, internal_price: 25, external_price: 40)
          shop_log_in!(user)

          post memberships_path, params: { membership: { membership_tier_id: tier.id } }

          expect(response).to redirect_to(your_memberships_memberships_path)
          reference = response.headers["X-Request-Id"].first(8)
          expect(flash[:alert]).to eq(I18n.t("errors.memberships.checkout_failed", reference: reference))
          expect(Membership.pluck(:status, :shopify_draft_order_id)).to eq([["pending", nil]])
        end
      end
    end
  end
end
