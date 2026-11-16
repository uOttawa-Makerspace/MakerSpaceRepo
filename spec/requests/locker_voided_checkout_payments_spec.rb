# frozen_string_literal: true

require "rails_helper"

# A locker payment made through a checkout that was voided (the rental left awaiting payment, or started a new term),
# end to end: what the payment, the rental and the checkout records become, what staff may do next, and what the
# voided draft cleanup reports. Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe "Locker payments on voided checkouts", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:tag) { LockerRental.draft_order_operating_tag }
  let(:staff) { create(:user, :staff) }
  let(:old_id) { "gid://shopify/DraftOrder/31" }
  let!(:fake) { stub_shopify_admin!.tap { |f| f.draft_id = "gid://shopify/DraftOrder/32" } }
  let(:reports) { [] }

  around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

  before do
    ActionMailer::Base.deliveries.clear
    allow_any_instance_of(ShopOrderApplier).to receive(:draft_order_metafields).and_return(nil)
    allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
  end

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
  end

  # The rental stores draft `gid` with its open checkout, as storing a new draft writes them.
  def with_draft(rental, gid = old_id)
    rental.transaction do
      rental.update_column(:shopify_draft_order_id, gid)
      rental.open_checkout_record(gid)
    end
    fake.draft_pages = [[{ "id" => gid, "status" => "OPEN", "tags" => [tag, "locker_rental:#{rental.id}"] }]]
    rental.reload
  end

  def pay(rental, id:, draft: old_id)
    params = { id: id, tags: [tag], total_price: "20.00", currency: "CAD",
               line_items: [{ title: "TEST locker on #{Rails.env} environment.", price: "20.00", quantity: 1 }],
               metafields: [{ namespace: "makerepo", key: "locker_db_reference", value: rental.id.to_s }] }
    params[:draft_order_id] = draft.split("/").last.to_i if draft
    perform_enqueued_jobs(only: ApplyProcessedOrderJob) { signed_orders_paid(params) }
    expect(response).to have_http_status(:ok)
    LockerPayment.find_by!(shopify_order_id: id.to_s)
  end

  def checkout(rental, gid = old_id) = PaymentCheckout.find_by!(reference: rental, provider_id: gid)

  def update_state(rental, state)
    patch locker_rental_path(rental), params: { locker_rental: { state: state, locker_id: rental.locker_id } }
  end

  describe "a payment through last term's checkout after a new term began" do
    let(:rental) { with_draft(create(:locker_rental, :active, owned_until: 1.week.ago)) }

    before do
      fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }] # the old draft stays payable for now
      log_in!(staff)
      update_state(rental, "await_payment")
    end

    it "is applied to the new term" do
      payment = pay(rental, id: 7001)
      expect(payment).to have_attributes(status: "applied", hold_reason: nil)
      expect(rental.reload.state).to eq("active")
    end
  end

  describe "a cancelled rental with a held payment" do
    let(:rental) { create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) } }

    before do
      pay(rental, id: 7002, draft: nil)
      log_in!(staff)
    end

    it "can be sent back to awaiting payment by staff" do
      update_state(rental, "await_payment")
      expect(rental.reload.state).to eq("await_payment")
    end
  end

  describe "a rental that leaves awaiting payment" do
    let(:rental) { with_draft(create(:locker_rental, :await_payment)) }

    before { log_in!(staff) }

    it "keeps its open checkout open when staff send it back to review" do
      update_state(rental, "reviewing")
      expect(rental.reload.state).to eq("reviewing")
      expect(checkout(rental).status).to eq("open")
      expect(fake.deleted_ids).to be_empty
    end

    it "keeps its open checkout open when staff assign it active" do
      update_state(rental, "active")
      expect(rental.reload.state).to eq("active")
      expect(checkout(rental).status).to eq("open")
    end
  end

  it "a held payment settled by an assignment pays the checkout of the draft the rental stores now" do
    rental = with_draft(create(:locker_rental, :await_payment))
    rental.rented_by.deactivate!
    payment = pay(rental, id: 7003)
    expect(payment).to have_attributes(status: "held", hold_reason: "renter_ineligible")
    newer = "gid://shopify/DraftOrder/33"
    LockerRental.transaction do
      rental.update_column(:shopify_draft_order_id, newer)
      rental.open_checkout_record(newer) # the paid draft's checkout is replaced
    end
    rental.rented_by.reload.reactivate!

    LockerRental.transaction do
      rental.lock!
      expect(payment.mark_applied!(by: staff)).to be(true)
    end
    expect(checkout(rental, newer).status).to eq("paid")
  end

  it "the cleanup reports a voided draft found paid after its payment arrived" do
    rental = with_draft(create(:locker_rental, :active, owned_until: 1.week.ago))
    fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }]
    log_in!(staff)
    update_state(rental, "await_payment")
    pay(rental, id: 7004)
    fake.draft_statuses[old_id] = "COMPLETED"
    reports.clear

    travel PaymentCheckout::CLEANUP_LEASE
    LockerVoidedDraftCleanupJob.perform_now
    expect(checkout(rental)).to have_attributes(status: "void", cleanup_status: "paid")
    expect(reports.map(&:first).map(&:message)).to include(LockerRental::VoidedDraftCleanup::PAID_MESSAGE)
  end
end
