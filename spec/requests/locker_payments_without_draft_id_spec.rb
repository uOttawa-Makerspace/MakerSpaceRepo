# frozen_string_literal: true

require "rails_helper"

# Locker payments whose Shopify order does not name the draft it was paid through. The orders/paid and
# orders/fulfilled bodies Shopify sends for an order made from a draft order carry no draft_order_id (source_name
# "shopify_draft_order", no draft id field), so these examples use that shape. They pin what happens today when such a
# payment arrives through a checkout that was voided, and when a legacy draft on a rental that no longer awaits payment
# is found still payable. Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe "Locker payments whose order names no draft", type: :request do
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

  # The body Shopify sends for an order made from a draft order: no draft_order_id.
  def pay_as_shopify_sends(rental, id:)
    params = { id: id, tags: [tag], total_price: "20.00", currency: "CAD", financial_status: "paid",
               source_name: "shopify_draft_order", admin_graphql_api_id: "gid://shopify/Order/#{id}",
               line_items: [{ title: "TEST locker on #{Rails.env} environment.", price: "20.00", quantity: 1 }],
               metafields: [{ namespace: "makerepo", key: "locker_db_reference", value: rental.id.to_s }] }
    perform_enqueued_jobs(only: ApplyProcessedOrderJob) { signed_orders_paid(params) }
    expect(response).to have_http_status(:ok)
    LockerPayment.find_by!(shopify_order_id: id.to_s)
  end

  def update_state(rental, state)
    patch locker_rental_path(rental), params: { locker_rental: { state: state, locker_id: rental.locker_id } }
  end

  def held_reports = reports.map(&:first).grep(LockerPayment::Held)

  describe "a payment through a checkout voided while Shopify kept the draft" do
    let(:rental) { with_draft(create(:locker_rental, :await_payment)) }

    before do
      fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }] # the voided draft stays payable for now
      log_in!(staff)
    end

    it "activates a rental staff sent back to review, without review, and holds nothing" do
      update_state(rental, "reviewing")
      expect(PaymentCheckout.find_by!(reference: rental, provider_id: old_id))
        .to have_attributes(status: "void", cleanup_status: "pending")

      payment = pay_as_shopify_sends(rental, id: 8101)
      expect(payment).to have_attributes(status: "applied", hold_reason: nil, shopify_draft_order_id: nil)
      expect(rental.reload.state).to eq("active")
      expect(held_reports).to be_empty
    end

    it "applies a second payment to a rental staff already assigned active (paid at the desk), with no hold and no report" do
      update_state(rental, "active")
      expect(rental.reload).to have_attributes(state: "active", paid_at: nil)

      payment = pay_as_shopify_sends(rental, id: 8102)
      expect(payment).to have_attributes(status: "applied", hold_reason: nil)
      expect(rental.locker_payments.held).to be_empty
      expect(held_reports).to be_empty
    end
  end

  describe "a legacy draft stored by an active rental with no payment time" do
    let(:rental) { create(:locker_rental, :active).tap { |r| r.update_column(:shopify_draft_order_id, old_id) } }

    before do
      # A draft made before drafts carried a rental marker: only the environment's locker tag.
      fake.draft_pages = [[{ "id" => old_id, "status" => "OPEN", "tags" => [tag] }]]
    end

    it "is recorded as an open checkout by the records check, is never queued for removal, and a payment through it is applied" do
      rental
      LockerPaymentRecordsCheckJob.perform_now
      checkout = PaymentCheckout.find_by!(reference: rental, provider_id: old_id)
      expect(checkout).to have_attributes(status: "open", cleanup_status: nil)

      travel 2.days
      LockerVoidedDraftCleanupJob.perform_now
      expect(checkout.reload).to have_attributes(status: "open", cleanup_status: nil)
      expect(fake.deleted_ids).to be_empty

      payment = pay_as_shopify_sends(rental, id: 8103)
      expect(payment).to have_attributes(status: "applied", hold_reason: nil)
      expect(held_reports).to be_empty
    end
  end
end
