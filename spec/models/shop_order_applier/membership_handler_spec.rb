# frozen_string_literal: true

require "rails_helper"

# The membership part of applying a paid order: which membership it pays or grants, and what it reports for staff
# (wording and ids) when it cannot. Shopify's metafield lookup is stubbed at the HTTP boundary.
RSpec.describe ShopOrderApplier::MembershipHandler do
  include ShopOrderApplierSpecHelpers

  let(:user) { create(:user, :regular_user) }
  let!(:tier) { create(:membership_tier, title_en: "Semester", title_fr: "Session", duration: 120) }
  let!(:reports) { capture_reports }
  let(:lookup_answer) { { "data" => { "node" => nil } } }

  before do
    prime_shopify_context!
    @lookups = []
    stub_request(:post, shopify_graphql_url).to_return do |request|
      @lookups << JSON.parse(request.body)
      { status: 200, headers: ShopifyHttpHelpers::JSON_HEADERS, body: lookup_answer.to_json }
    end
  end

  def order(**extra)
    { id: 7101, admin_graphql_api_id: "gid://shopify/Order/7101", tags: [Membership.draft_order_operating_tag],
      customer: { email: user.email }, line_items: [{ title: "Semester", quantity: 1 }] }.merge(extra)
  end

  def reported = reports.map { |error, context| [error.class, error.message, context] }

  describe "an order with no line items" do
    it "is reported, grants nothing and asks Shopify nothing" do
      apply_order(order(line_items: []))

      expect(reported).to eq([[ShopOrderApplier::UnresolvedMembershipOrder, "membership order 7101 has no line items",
                               { shopify_order_id: "7101" }]])
      expect(Membership.count).to eq(0)
      expect(@lookups).to be_empty
    end

    it "is reported the same when the payload has no line_items at all" do
      apply_order(order.except(:line_items))

      expect(reported.map(&:second)).to eq(["membership order 7101 has no line items"])
      expect(@lookups).to be_empty
    end
  end

  describe "an order that names no membership" do
    it "grants a paid membership of the tier a line names to the customer, and reports nothing" do
      apply_order(order)

      expect(user.memberships.paid.map(&:membership_tier)).to eq([tier])
      expect(reports).to be_empty
    end

    it "is reported when it has no customer email" do
      apply_order(order(customer: { email: "" }))

      expect(reported).to eq([[ShopOrderApplier::UnresolvedMembershipOrder,
                               "membership order 7101 has no membership reference and no customer email",
                               { shopify_order_id: "7101" }]])
      expect(Membership.count).to eq(0)
    end

    it "is reported when its customer is not a user" do
      apply_order(order(customer: { email: "nobody@example.test" }))

      expect(reported.map(&:second))
        .to eq(["membership order 7101 has no membership reference and its customer is not a user"])
      expect(Membership.count).to eq(0)
    end

    it "is reported when no line item names a tier" do
      apply_order(order(line_items: [{ title: "Mystery Box", quantity: 1 }]))

      expect(reported.map(&:second))
        .to eq(["membership order 7101 has no membership reference and no line item names a tier"])
      expect(Membership.count).to eq(0)
    end
  end

  describe "an order whose reference lookup Shopify refused for good" do
    let(:lookup_answer) { { "errors" => [{ "extensions" => { "code" => "ACCESS_DENIED" } }] } }

    it "grants nothing by email and title, and only the refusal is reported" do
      apply_order(order)

      expect(Membership.count).to eq(0)
      expect(reported.map(&:first)).to eq([ShopOrderApplier::MetafieldLookupRejected])
    end
  end

  describe "an order that names its membership" do
    def named(id) = order(metafields: [makerepo_field("membership_db_reference", id)])

    it "reports a membership that does not exist, with the reference" do
      order = apply_order(named(999_999))

      expect(reported).to eq([[ShopOrderApplier::UnknownMembership,
                               "membership order 7101 references unknown membership 999999",
                               { shopify_order_id: "7101" }]])
      expect(order.last_error).to eq("refused: membership reference 999999 not found")
    end

    it "reports a membership that is not pending, with its id and status" do
      paid = create(:membership, user: user, membership_tier: tier, status: "paid")

      apply_order(named(paid.id))

      expect(reported).to eq([[ShopOrderApplier::MembershipNotPending,
                               "membership order 7101 references membership #{paid.id} is paid, not pending",
                               { shopify_order_id: "7101", membership_id: paid.id }]])
    end
  end

  describe ".metafield_key" do
    it "names the membership reference only for an order with line items" do
      expect(described_class.metafield_key({ "line_items" => [{ "title" => "Semester" }] }))
        .to eq("membership_db_reference")
      expect(described_class.metafield_key({ "line_items" => [] })).to be_nil
      expect(described_class.metafield_key({})).to be_nil
    end
  end

  describe ".tier_named" do
    it "finds the tier a line item's title names, whatever its case and surrounding spaces" do
      expect(described_class.tier_named({ "title" => "  SEMESTER  " })).to eq(tier)
      expect(described_class.tier_named({ "title" => "session" })).to eq(tier)
      expect(described_class.tier_named(ActiveSupport::HashWithIndifferentAccess.new(title: "Semester"))).to eq(tier)
    end

    it "finds no tier for a line item without a title, or one that is not a hash" do
      expect(described_class.tier_named({})).to be_nil
      expect(described_class.tier_named({ "title" => nil })).to be_nil
      expect(described_class.tier_named(nil)).to be_nil
      expect(described_class.tier_named(%w[Semester])).to be_nil
    end
  end
end
