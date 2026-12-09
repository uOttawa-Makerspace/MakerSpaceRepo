# frozen_string_literal: true

require "rails_helper"

# When a rental starts a new term, last term's open checkout is voided and its Shopify draft is queued for removal:
# the request tries once, and the hourly cleanup tries again until Shopify settles it. Shopify is stubbed
# (FakeShopifyAdmin).
RSpec.describe "Locker voided draft cleanup", type: :request,
  mutant_expression: ["LockerRentalsController*", "LockerVoidedDraftCleanupJob*"] do
  include ActiveSupport::Testing::TimeHelpers

  let(:staff) { create(:user, :staff) }
  let(:old_id) { "gid://shopify/DraftOrder/31" }
  let(:old_tags) { [LockerRental.draft_order_operating_tag, "locker_rental:#{rental.id}"] }
  let!(:fake) { stub_shopify_admin!.tap { |f| f.draft_id = old_id } }
  let(:rental) { create(:locker_rental, :active, owned_until: 1.week.ago) }
  let(:reports) { [] }

  around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

  before do
    allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
    rental.update_column(:shopify_draft_order_id, old_id)
    PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: old_id, status: :open,
                            term: rental.owned_until.to_date)
    fake.draft_pages = [[{ "id" => old_id, "status" => "OPEN", "tags" => old_tags, "createdAt" => 2.hours.ago.iso8601 }]]
  end

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
  end

  def checkout = PaymentCheckout.find_by!(reference: rental, provider_id: old_id)

  def summaries = reports.map(&:first).grep(LockerRental::VoidedDraftCleanup::Unresolved).map(&:message)

  it "words the background-removal notice in French too" do
    expect(I18n.t("lockers.flash.rental_updated_old_link_pending", locale: :fr))
      .to eq("Location de casier mise à jour. Le lien de paiement Shopify précédent n'a pas encore pu être retiré; " \
             "il le sera en arrière-plan.")
  end

  it "staff see the background-removal notice when another attempt holds the old draft, which stays queued" do
    allow_any_instance_of(PaymentCheckout).to receive(:claim_cleanup).and_return(false)
    log_in!(staff)

    patch locker_rental_path(rental), params: { locker_rental: { state: "await_payment" } }
    expect(flash[:notice]).to eq(I18n.t("lockers.flash.rental_updated_old_link_pending"))
    expect(fake.calls).to be_empty
    expect(checkout).to have_attributes(cleanup_status: "pending", cleanup_attempted_at: nil)
  end

  it "staff starting a new term whose old draft is deleted at once see the plain update notice" do
    log_in!(staff)

    patch locker_rental_path(rental), params: { locker_rental: { state: "await_payment" } }
    expect(flash[:notice]).to eq(I18n.t("lockers.flash.rental_updated"))
    expect(checkout.cleanup_status).to eq("deleted")
  end

  it "a refused delete at the new term is not told as a cancellation, and the next hourly run removes the draft" do
    fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }]
    log_in!(staff)

    patch locker_rental_path(rental), params: { locker_rental: { state: "await_payment" } }
    expect(flash[:alert]).to be_nil
    expect(flash[:notice]).to eq(I18n.t("lockers.flash.rental_updated_old_link_pending"))
    expect(flash[:notice]).to include("removed in the background")
    expect(rental.reload).to have_attributes(state: "await_payment", shopify_draft_order_id: old_id)
    expect(checkout).to have_attributes(status: "void", cleanup_status: "pending", cleanup_queued_at: Time.current,
                                        cleanup_attempted_at: Time.current)
    expect(summaries).to eq([LockerRental::VoidedDraftCleanup::SUMMARY_MESSAGE])

    fake.delete_user_errors = []
    fake.calls.clear
    LockerVoidedDraftCleanupJob.perform_now
    expect(fake.deleted_ids).to be_empty # still held by the request's attempt

    travel PaymentCheckout::CLEANUP_LEASE
    LockerVoidedDraftCleanupJob.perform_now
    expect(fake.deleted_ids).to eq([old_id])
    expect(checkout.cleanup_status).to eq("deleted")
    expect(rental.reload.shopify_draft_order_id).to be_nil

    travel 2.hours
    fake.calls.clear
    LockerVoidedDraftCleanupJob.perform_now
    expect(fake.calls).to be_empty # settled: a second run does nothing
  end

  it "a renewal removes last term's open draft at once and records it on the checkout" do
    log_in!(rental.rented_by)

    patch renew_locker_rental_path(rental)
    expect(flash[:notice]).to eq(I18n.t("lockers.flash.renewal_started"))
    expect(fake.deleted_ids).to eq([old_id])
    expect(checkout).to have_attributes(status: "void", cleanup_status: "deleted")
    expect(rental.reload.shopify_draft_order_id).to be_nil
    expect(reports).to be_empty
  end

  it "a renewal whose last-term draft turns out paid never deletes it, records and reports it" do
    fake.draft_statuses[old_id] = "COMPLETED"
    log_in!(rental.rented_by)

    patch renew_locker_rental_path(rental)
    expect(fake.deleted_ids).to be_empty
    expect(checkout).to have_attributes(status: "paid", cleanup_status: "paid")
    expect(summaries).to eq([LockerRental::VoidedDraftCleanup::PAID_MESSAGE])
    expect(reports.first.last[:context]).to include(payment_checkout_ids: [checkout.id])
  end
end
