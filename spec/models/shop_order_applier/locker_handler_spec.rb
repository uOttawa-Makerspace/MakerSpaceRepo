# frozen_string_literal: true

require "rails_helper"

# The locker part of applying a paid order: what the payment row records and what is reported for staff (wording
# and ids) when the order names no rental or an unknown one (the webhook specs cover the payment flows). Shopify's
# metafield lookup is stubbed at the HTTP boundary.
RSpec.describe ShopOrderApplier::LockerHandler,
               mutant_expression: ["ShopOrderApplier::LockerHandler*", "ProcessedOrder.voided_cancellation_applied?"] do
  include ShopOrderApplierSpecHelpers

  let(:rental) { create(:locker_rental, :await_payment) }
  let(:locker_title) { "TEST locker on #{Rails.env} environment." }
  let!(:reports) { capture_reports }

  before do
    block_external_http!
    prime_shopify_context!
    stub_shopify_graphql("query NodeMetafields", { "node" => nil })
  end

  def locker_order(id, reference: rental.id, **extra)
    fields = reference ? [makerepo_field("locker_db_reference", reference)] : []
    { id: id, admin_graphql_api_id: "gid://shopify/Order/#{id}", tags: [LockerRental.draft_order_operating_tag],
      metafields: fields, currency: "CAD", total_price: "25.00",
      line_items: [{ title: locker_title, price: "25.00", quantity: 1 }] }.merge(extra)
  end

  def reported = reports.map { |error, context| [error.class, error.message, context] }

  it "records the currency, at most 8 characters of it, and none for a blank one" do
    apply_order(locker_order(7401))
    apply_order(locker_order(7402, currency: "ABCDEFGHIJK"))
    apply_order(locker_order(7403, currency: ""))

    expect(LockerPayment.order(:shopify_order_id).pluck(:shopify_order_id, :currency))
      .to eq([%w[7401 CAD], %w[7402 ABCDEFGH], ["7403", nil]])
  end

  it "records a currency that is not text as text" do
    apply_order(locker_order(7407, currency: 978))

    expect(LockerPayment.sole.currency).to eq("978")
  end

  describe "a payment whose voided cancellation was applied first" do
    def cancelled_first(id)
      apply_order(locker_order(id, financial_status: "voided"), topic: "orders/cancelled")
    end

    it "reverses a cash payment and sends the rental back to awaiting payment" do
      cancelled_first(7408)

      apply_order(locker_order(7408, financial_status: "pending"), topic: "orders/fulfilled")

      expect(LockerPayment.sole.reversed_at).to be_present
      expect(rental.reload).to be_await_payment
    end

    it "leaves a card payment applied" do
      cancelled_first(7409)

      apply_order(locker_order(7409, financial_status: "paid"))

      expect(LockerPayment.sole).to have_attributes(status: "applied", reversed_at: nil)
      expect(rental.reload).to be_active
    end

    it "changes nothing for a cash delivery of an order its card payment already recorded" do
      apply_order(locker_order(7410, financial_status: "paid"))
      cancelled_first(7410)

      fulfilled = apply_order(locker_order(7410, financial_status: "pending"), topic: "orders/fulfilled")

      expect(fulfilled.status).to eq("applied")
      expect(LockerPayment.sole.reversed_at).to be_nil
    end

    it "reports a reversal that keeps the rental as it is, with the order id" do
      rental.update!(state: :cancelled)
      cancelled_first(7411)

      fulfilled = apply_order(locker_order(7411, financial_status: "pending"), topic: "orders/fulfilled")

      payment = LockerPayment.sole
      expect(fulfilled.last_error)
        .to eq("refused: locker payment #{payment.id} reversed, rental #{rental.id} kept: payment_not_applied")
      expect(reported).to include([ShopOrderApplier::LockerReversalKept,
                                   "locker order 7411 was voided; its rental was kept: payment_not_applied",
                                   { shopify_order_id: "7411", locker_payment_id: payment.id,
                                     locker_rental_id: rental.id }])
    end
  end

  it "names each figure it could not read in its report" do
    apply_order(locker_order(7404, total_price: "bad",
                                   line_items: [{ title: locker_title, price: "oops", quantity: 1 }]))

    expect(reports.map { |error, _| error.message }).to contain_exactly(
      "paid locker order 7404: locker line amount is malformed or out of range; stored as nil (rental #{rental.id})",
      "paid locker order 7404: order total is malformed or out of range; stored as nil (rental #{rental.id})"
    )
  end

  it "reports an order that names no locker rental, with the order id" do
    apply_order(locker_order(7405, reference: nil))

    expect(reported).to eq([[ShopOrderApplier::LockerOrderWithoutReference,
                             "locker order 7405 carries no locker_db_reference",
                             { shopify_order_id: "7405" }]])
  end

  it "reports an order that names an unknown locker rental, with both ids" do
    apply_order(locker_order(7406, reference: 999_999))

    expect(reported).to eq([[ShopOrderApplier::UnknownLockerRental,
                             "locker order 7406 references unknown locker rental 999999",
                             { locker_rental_id: "999999", shopify_order_id: "7406" }]])
    expect(LockerPayment.count).to eq(0)
  end
end
