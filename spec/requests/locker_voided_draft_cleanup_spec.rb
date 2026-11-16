# frozen_string_literal: true

require "rails_helper"

# When a rental starts a new term, last term's open checkout is voided. Its Shopify draft must then be removed, even
# when Shopify refuses the first attempt. Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe "Locker voided draft cleanup", type: :request do
  let(:staff) { create(:user, :staff) }
  let(:old_id) { "gid://shopify/DraftOrder/31" }
  let(:old_tags) { [LockerRental.draft_order_operating_tag, "locker_rental:#{rental.id}"] }
  let!(:fake) { stub_shopify_admin!.tap { |f| f.draft_id = old_id } }
  let(:rental) { create(:locker_rental, :active) }
  let(:reports) { [] }

  before do
    allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
    rental.update_column(:shopify_draft_order_id, old_id)
    PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: old_id, status: :open,
                            term: rental.owned_until.to_date)
    fake.draft_pages = [[{ "id" => old_id, "status" => "OPEN", "tags" => old_tags, "createdAt" => 2.hours.ago.iso8601 }]]
    post login_authentication_path, params: { username_email: staff.username, password: "asa32A353#" }
  end

  def checkout = PaymentCheckout.find_by!(reference: rental, provider_id: old_id)

  it "a refused delete at the new term leaves last term's draft stored and payable, and the hourly sweep keeps it" do
    fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }]

    patch locker_rental_path(rental), params: { locker_rental: { state: "await_payment" } }
    expect(flash[:alert]).to eq(I18n.t("errors.lockers.draft_not_removed_staff"))
    expect(rental.reload).to have_attributes(state: "await_payment", shopify_draft_order_id: old_id)
    expect(checkout.status).to eq("void")

    fake.delete_user_errors = []
    fake.calls.clear
    LockerRental::DraftSweep.run
    expect(fake.deleted_ids).to be_empty
    expect(rental.reload.shopify_draft_order_id).to eq(old_id)
  end
end
