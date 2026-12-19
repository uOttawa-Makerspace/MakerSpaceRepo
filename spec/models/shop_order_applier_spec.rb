# frozen_string_literal: true

require "rails_helper"

# The handler registry: which handlers apply a PaymentEvent (what applying does: apply_processed_order_job_spec.rb and
# shop_order_routing_spec.rb).
RSpec.describe ShopOrderApplier do
  def event(*kinds, cash: false, cancelled: false)
    references = kinds.map { |k| Payments::Reference.new(kind: k) }
    Payments::PaymentEvent.new(provider: "shopify", provider_ref: "1", references: references,
                               amount: nil, paid_at: Time.current, cash: cash, cancelled: cancelled)
  end

  describe ".handlers_for",
           mutant_expression: ["ShopOrderApplier", "ShopOrderApplier::Handler",
                               "ShopOrderApplier::LockerCancellationHandler"] do
    it "maps each kind to its handler, in the registry's order whatever the order of the references" do
      expect(described_class.handlers_for(event("cc_money", "membership", "locker")))
        .to eq([described_class::LockerHandler, described_class::MembershipHandler, described_class::CcMoneyHandler])
    end

    it "has no handler for job orders or an event that names nothing" do
      expect(described_class.handlers_for(event("job_order"))).to eq([])
      expect(described_class.handlers_for(event)).to eq([])
    end

    it "applies a cash payment only with a handler that takes cash" do
      expect(described_class.handlers_for(event("locker", "membership", "cc_money", cash: true)))
        .to eq([described_class::LockerHandler])
      expect(described_class.handlers_for(event("membership", cash: true))).to eq([])
    end

    it "has only the locker cancellation handler for a cancellation, and none for any other product" do
      expect(described_class.handlers_for(event("locker", "membership", "cc_money", cancelled: true)))
        .to eq([described_class::LockerCancellationHandler])
      expect(described_class.handlers_for(event("membership", "cc_money", "job_order", cancelled: true))).to eq([])
      expect(described_class::LockerCancellationHandler.kind).to eq("locker")
    end

    it "has a handler for every kind but job orders" do
      expect(described_class::HANDLERS.keys).to eq(Payments::Reference::KINDS - ["job_order"])
    end
  end

  describe ".stores?" do
    it "stores a payment some handler applies, and no other" do
      expect(described_class.stores?(event("membership"))).to be(true)
      expect(described_class.stores?(event("job_order"))).to be(false)
      expect(described_class.stores?(event("membership", cash: true))).to be(false)
    end

    it "stores the cancellation of an order for any tracked product, and of no other order" do
      %w[locker membership cc_money job_order].each do |kind|
        expect(described_class.stores?(event(kind, cancelled: true))).to be(true), kind
      end
      expect(described_class.stores?(event("locker", "membership", cancelled: true))).to be(true)
      expect(described_class.stores?(event(cancelled: true))).to be(false)
    end
  end

  describe "a handler" do
    it "knows its kind from the registry" do
      expect(described_class::HANDLERS.values.map(&:kind)).to eq(described_class::HANDLERS.keys)
    end
  end

  it "applies an order whose metafield lookup did not run as one without a reference" do
    rental = create(:locker_rental, :await_payment)
    order, = ProcessedOrder.receive!(provider: "shopify", order_id: 7501, topic: "orders/paid",
                                     payload: { "id" => 7501, "tags" => [LockerRental.draft_order_operating_tag] })
    allow_any_instance_of(described_class).to receive(:resolve_references)
    reports = []
    allow(Rails.error).to receive(:report) { |error, **| reports << error.class }
    described_class.new(order).call
    expect([order.reload.status, rental.reload.state]).to eq(%w[applied await_payment])
    expect(reports).to eq([described_class::LockerOrderWithoutReference])
  end

  describe "applying a stored order" do
    include ShopOrderApplierSpecHelpers
    include ActiveJob::TestHelper

    let(:user) { create(:user, :regular_user) }
    let(:tier) { create(:membership_tier, title_en: "Semester", title_fr: "Session", duration: 120) }
    let(:membership_tag) { Membership.draft_order_operating_tag }
    let(:locker_tag) { LockerRental.draft_order_operating_tag }
    let(:report_calls) { [] }

    before do
      block_external_http!
      prime_shopify_context!
      allow(Rails.error).to receive(:report) { |error, **opts| report_calls << [error, opts] }
    end

    def membership_order(id, **extra)
      { id: id, admin_graphql_api_id: "gid://shopify/Order/#{id}", tags: [membership_tag],
        customer: { email: user.email }, line_items: [{ title: "Semester", quantity: 1 }] }.merge(extra)
    end

    # Answers the metafield lookup with `fields`, and returns the owner ids it was asked for.
    def lookup_answers(*fields)
      edges = fields.map { |f| { "node" => f } }
      seen = stub_shopify_graphql("query NodeMetafields", { "node" => { "metafields" => { "edges" => edges } } })
      -> { seen.map { |r| r[:body].dig("variables", "ownerId") } }
    end

    it "reports a problem as handled, with severity error, the order id and the branch's ids" do
      paid = create(:membership, user: user, membership_tier: tier, status: "paid")

      apply_order(membership_order(7301, metafields: [makerepo_field("membership_db_reference", paid.id)]))

      error, opts = report_calls.sole
      expect(error.message).to eq("membership order 7301 references membership #{paid.id} is paid, not pending")
      expect(opts).to eq(handled: true, severity: :error, context: { shopify_order_id: "7301", membership_id: paid.id })
    end

    it "changes nothing and reports nothing for an order that is already applied" do
      membership = create(:membership, user: user, membership_tier: tier, status: "pending")
      reference = makerepo_field("membership_db_reference", membership.id)
      order = apply_order(membership_order(7302, metafields: [reference]))
      membership.update!(status: "revoked")

      expect { described_class.new(order).call }.not_to(change { [order.reload.attributes, membership.reload.status] })
      expect(report_calls).to be_empty
    end

    it "refuses to run inside a caller's transaction, naming itself" do
      order, = ProcessedOrder.receive!(provider: "shopify", order_id: 7303, topic: "orders/paid",
                                       payload: JSON.parse(membership_order(7303).to_json))
      lookup_answers

      ApplicationRecord.transaction do
        expect { described_class.new(order).call }
          .to raise_error(ArgumentError, "apply_processed_order must run as its own transaction")
      end
    end

    it "raises a failure before its transaction for an order another run already applied" do
      order, = ProcessedOrder.receive!(provider: "shopify", order_id: 7304, topic: "orders/paid",
                                       payload: JSON.parse(membership_order(7304).to_json))
      order.update!(status: "applied", applied_at: Time.current)
      stub_request(:post, shopify_graphql_url).to_return(status: 503)

      expect { described_class.new(order).call }.to raise_error(Payments::ShopifyAdapter::Metafields::FAILED)
      expect(report_calls).to be_empty
    end

    it "asks Shopify for the order's own metafields when the draft_order_id is blank" do
      asked = lookup_answers
      apply_order(membership_order(7305, draft_order_id: ""))
      apply_order(membership_order(7306, draft_order_id: nil))

      expect(asked.call).to eq(%w[gid://shopify/Order/7305 gid://shopify/Order/7306])
    end

    it "reads a reference only from the payload's makerepo metafield of that key" do
      rental = create(:locker_rental, :await_payment)
      bystander = create(:locker_rental, :await_payment)
      fields = [{ value: bystander.id.to_s },
                { namespace: "custom", key: "locker_db_reference", value: bystander.id.to_s },
                { namespace: "makerepo", value: bystander.id.to_s }, makerepo_field("locker_db_reference", rental.id)]

      apply_order({ id: 7307, tags: [locker_tag], metafields: fields })

      expect([rental.reload.state, bystander.reload.state]).to eq(%w[active await_payment])
    end

    describe "a failure after the commit" do
      it "reports a report that fails as the problem report, and keeps the order applied" do
        calls = 0
        allow(Rails.error).to receive(:report) do |error, **opts|
          calls += 1
          raise ActiveRecord::ConnectionNotEstablished, "down" if calls == 1

          report_calls << [error, opts]
        end

        order = apply_order(membership_order(7308, metafields: [makerepo_field("membership_db_reference", 999_999)]))

        expect(order.status).to eq("applied")
        error, opts = report_calls.sole
        expect(error).to be_a(ApplyProcessedOrderJob::PostCommitSideEffectFailed)
        expect(opts).to eq(handled: true, severity: :error,
                           context: { shopify_order_id: "7308", side_effect: "problem_report",
                                      error_class: "ActiveRecord::ConnectionNotEstablished" })
      end

      it "reports a failure that no side effect of its own caught, with the error's class" do
        rental = create(:locker_rental, :await_payment)
        allow_any_instance_of(ActionMailer::MessageDelivery).to receive(:deliver_later)
          .and_raise(ActiveRecord::ConnectionNotEstablished, "queue down")

        reference = makerepo_field("locker_db_reference", rental.id)
        order = apply_order({ id: 7309, tags: [locker_tag], metafields: [reference] })

        expect([order.status, rental.reload.state]).to eq(%w[applied active])
        expect(report_calls.map { |_, opts| opts[:context] })
          .to include({ shopify_order_id: "7309", side_effect: "after_commit",
                        error_class: "ActiveRecord::ConnectionNotEstablished" })
      end
    end
  end
end
