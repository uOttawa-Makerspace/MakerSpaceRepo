# frozen_string_literal: true

require "rails_helper"

# Locker payments whose Shopify order does not name the draft it was paid through. The orders/paid and
# orders/fulfilled bodies Shopify sends for an order made from a draft order carry no draft_order_id (source_name
# "shopify_draft_order", no draft id field), only the draft's tags as one comma-separated string, so these examples use
# that shape. The checkout tag among those tags names the checkout the order was paid through. A legacy draft, made
# before drafts carried a checkout tag, names none. Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe "Locker payments whose order names no draft id", type: :request,
  mutant_expression: ["CustomWebhooksController*", "LockerRentalsController*"] do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:tag) { LockerRental.draft_order_operating_tag }
  let(:staff) { create(:user, :staff) }
  let(:old_id) { "gid://shopify/DraftOrder/41" }
  let!(:fake) { stub_shopify_admin!.tap { |f| f.draft_id = "gid://shopify/DraftOrder/42" } }
  let(:reports) { [] }

  around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

  before do
    allow_any_instance_of(ShopOrderApplier).to receive(:draft_order_metafields).and_return(nil)
    allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
  end

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
  end

  def with_draft(rental, gid = old_id)
    rental.transaction do
      rental.update_column(:shopify_draft_order_id, gid)
      rental.open_checkout_record(gid)
    end
    fake.draft_pages = [[{ "id" => gid, "status" => "OPEN", "tags" => [tag, "locker_rental:#{rental.id}"] }]]
    rental.reload
  end

  # The body Shopify sends for an order made from the rental's draft `old_id`: the draft's tags and no draft_order_id.
  # A legacy draft carries only the environment's locker tag.
  def pay_as_shopify_sends(rental, id:, legacy: false)
    params = { id: id, tags: legacy ? tag : draft_tags(rental), total_price: "20.00", currency: "CAD", financial_status: "paid",
               source_name: "shopify_draft_order", admin_graphql_api_id: "gid://shopify/Order/#{id}",
               line_items: [{ title: "TEST locker on #{Rails.env} environment.", price: "20.00", quantity: 1 }],
               metafields: [{ namespace: "makerepo", key: "locker_db_reference", value: rental.id.to_s }] }
    perform_enqueued_jobs(only: ApplyProcessedOrderJob) { signed_orders_paid(params) }
    expect(response).to have_http_status(:ok)
    LockerPayment.find_by!(shopify_order_id: id.to_s)
  end

  # The draft's tags as Shopify copies them onto the order; a draft with a checkout record carries its checkout tag.
  def draft_tags(rental)
    checkout = PaymentCheckout.find_by(reference: rental, provider_id: old_id)
    [tag, "locker_rental:#{rental.id}", checkout && Payments::ShopifyAdapter.checkout_tag(checkout.id)].compact.join(", ")
  end

  def update_state(rental, state)
    patch locker_rental_path(rental), params: { locker_rental: { state: state, locker_id: rental.locker_id } }
  end

  def held_reports = reports.map(&:first).grep(LockerPayment::Held)

  describe "a payment through a checkout voided while Shopify kept the draft",
    mutant_expression: ["CustomWebhooksController#orders_paid", "LockerRentalsController#update",
                        "ShopOrderApplier::LockerHandler"] do
    let(:rental) { with_draft(create(:locker_rental, :await_payment)) }

    before do
      fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }] # the voided draft stays payable for now
      log_in!(staff)
    end

    it "is held for a rental staff sent back to review, which stays in review, and staff are told" do
      update_state(rental, "reviewing")
      expect(PaymentCheckout.find_by!(reference: rental, provider_id: old_id))
        .to have_attributes(status: "void", cleanup_status: "pending")

      payment = pay_as_shopify_sends(rental, id: 8101)
      expect(payment).to have_attributes(status: "held", hold_reason: "checkout_void", shopify_draft_order_id: old_id)
      expect(rental.reload.state).to eq("reviewing")
      expect(held_reports.size).to eq(1)
    end

    it "is held as a second payment for a rental staff already assigned active (paid at the desk), and staff are told" do
      update_state(rental, "active")
      expect(rental.reload).to have_attributes(state: "active", paid_at: nil)

      payment = pay_as_shopify_sends(rental, id: 8102)
      expect(payment).to have_attributes(status: "held", hold_reason: "checkout_void", shopify_draft_order_id: old_id)
      expect(rental.locker_payments.held).to eq([payment])
      expect(held_reports.size).to eq(1)
    end
  end

  describe "a legacy draft stored by an active rental with no payment time",
    mutant_expression: ["CustomWebhooksController#orders_paid", "ShopOrderApplier::LockerHandler"] do
    let(:rental) { create(:locker_rental, :active).tap { |r| r.update_column(:shopify_draft_order_id, old_id) } }

    before do
      # A draft made before drafts carried a rental marker: only the environment's locker tag.
      fake.draft_pages = [[{ "id" => old_id, "status" => "OPEN", "tags" => [tag] }]]
    end

    it "is recorded void and queued by the records check, and the voided draft cleanup removes it" do
      rental
      LockerPaymentRecordsCheckJob.perform_now
      checkout = PaymentCheckout.find_by!(reference: rental, provider_id: old_id)
      expect(checkout).to have_attributes(status: "void", cleanup_status: "pending")

      travel 2.days
      LockerVoidedDraftCleanupJob.perform_now
      expect(checkout.reload).to have_attributes(status: "void", cleanup_status: "deleted")
      expect(fake.deleted_ids).to eq([old_id])
    end

    # The draft carries no checkout tag, so a payment through it before the cleanup removes it cannot be told apart.
    it "takes a payment made through it before the cleanup as a payment of the rental" do
      rental
      LockerPaymentRecordsCheckJob.perform_now

      payment = pay_as_shopify_sends(rental, id: 8103, legacy: true)
      expect(payment).to have_attributes(status: "applied", hold_reason: nil, shopify_draft_order_id: nil)
      expect(held_reports).to be_empty
    end
  end
end
