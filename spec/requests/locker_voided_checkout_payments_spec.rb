# frozen_string_literal: true

require "rails_helper"

# A locker payment made through a checkout that was voided (the rental left awaiting payment, or started a new term),
# end to end: what the payment, the rental and the checkout records become, what staff may do next, and what the
# voided draft cleanup reports. Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe "Locker payments on voided checkouts", type: :request,
  mutant_expression: ["LockerRentalsController*", "LockerPaymentsController*", "CustomWebhooksController*"] do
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

  # The order body Shopify sends for an order made from the draft `draft` (nil: an order made from no draft of the
  # rental): the draft's tags, its checkout tag among them, as a comma-separated string, and no draft_order_id.
  # `named_by: :draft_order_id` sends the draft's id instead of its tags, as an older order body did.
  def pay(rental, id:, draft: old_id, named_by: :tags)
    extra = draft && named_by == :draft_order_id ? { draft_order_id: draft.split("/").last.to_i } : {}
    pay_with_tags(rental, id: id, tags: order_tags(rental, (draft if named_by == :tags)), **extra)
  end

  def pay_with_tags(rental, id:, tags:, **extra)
    params = { id: id, tags: tags, total_price: "20.00", currency: "CAD", financial_status: "paid",
               source_name: "shopify_draft_order", admin_graphql_api_id: "gid://shopify/Order/#{id}",
               line_items: [{ title: "TEST locker on #{Rails.env} environment.", price: "20.00", quantity: 1 }],
               metafields: [{ namespace: "makerepo", key: "locker_db_reference", value: rental.id.to_s }], **extra }
    perform_enqueued_jobs(only: ApplyProcessedOrderJob) { signed_orders_paid(params) }
    expect(response).to have_http_status(:ok)
    LockerPayment.find_by!(shopify_order_id: id.to_s)
  end

  def order_tags(rental, draft)
    checkout_tag = draft && Payments::ShopifyAdapter.checkout_tag(checkout(rental, draft).id)
    [tag, "locker_rental:#{rental.id}", checkout_tag].compact.join(", ")
  end

  def checkout(rental, gid = old_id) = PaymentCheckout.find_by!(reference: rental, provider_id: gid)

  def update_state(rental, state)
    patch locker_rental_path(rental), params: { locker_rental: { state: state, locker_id: rental.locker_id } }
  end

  describe "a payment through last term's checkout after a new term began",
    mutant_expression: ["LockerRentalsController*", "LockerPaymentsController*", "CustomWebhooksController*",
                        "ShopOrderApplier::LockerHandler"] do
    let(:rental) { with_draft(create(:locker_rental, :active, owned_until: 1.week.ago)) }

    before do
      fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }] # the old draft stays payable for now
      log_in!(staff)
      update_state(rental, "await_payment")
    end

    it "is held as paid through a voided checkout, not applied to the new term, and shown to staff" do
      payment = pay(rental, id: 7001)
      expect(payment).to have_attributes(status: "held", hold_reason: "checkout_void", shopify_draft_order_id: old_id)
      expect(rental.reload).to have_attributes(state: "await_payment", paid_at: nil, shopify_draft_order_id: nil)
      # the record says the money arrived; the hold keeps it off the rental
      expect(checkout(rental)).to have_attributes(status: "paid", cleanup_status: "paid", term: 1.week.ago.to_date)
      expect(payment.ledger_entry).to have_attributes(kind: "payment", amount: BigDecimal("20.00"))
      expect(reports.map(&:first)).to include(be_a(LockerPayment::Held))

      get locker_rental_path(rental)
      expect(response.body).to include(CGI.escapeHTML(I18n.t("lockers.held_payments.reasons.checkout_void")))
      get admin_locker_rentals_path
      expect(response.body).to include(locker_rental_path(rental))
    end

    it "is not settled by assigning the rental active; staff refund it" do
      payment = pay(rental, id: 7005)
      update_state(rental, "active")
      expect(rental.reload.state).to eq("active")
      expect(payment.reload).to have_attributes(status: "held", hold_reason: "checkout_void")

      patch locker_rental_locker_payment_path(rental, payment), params: { resolution: "refunded" }
      expect(payment.reload.status).to eq("refunded")
    end

    it "an order body that names its draft by draft_order_id instead of the checkout tag is held the same way" do
      payment = pay(rental, id: 7018, named_by: :draft_order_id)
      expect(payment).to have_attributes(status: "held", hold_reason: "checkout_void", shopify_draft_order_id: old_id)
      expect(rental.reload).to have_attributes(state: "await_payment", paid_at: nil)
      expect(checkout(rental)).to have_attributes(status: "paid", cleanup_status: "paid")
    end

    it "holds a cash payment (orders/fulfilled) through the voided checkout the same way" do
      params = { id: 7022, tags: order_tags(rental, old_id), total_price: "20.00", currency: "CAD",
                 financial_status: "pending", source_name: "shopify_draft_order",
                 fulfillments: [{ created_at: Time.current.iso8601 }],
                 line_items: [{ title: "TEST locker on #{Rails.env} environment.", price: "20.00", quantity: 1 }],
                 metafields: [{ namespace: "makerepo", key: "locker_db_reference", value: rental.id.to_s }] }
      perform_enqueued_jobs(only: ApplyProcessedOrderJob) { signed_orders_fulfilled(params) }

      expect(LockerPayment.find_by!(shopify_order_id: "7022"))
        .to have_attributes(status: "held", hold_reason: "checkout_void", shopify_draft_order_id: old_id)
      expect(rental.reload.state).to eq("await_payment")
    end

    it "holds the locker payment of an order that also buys CC Money the same way" do
      cc_line = { product_id: Payments::ShopifyAdapter::Order::CC_PRODUCT_ID, price: "10.00", quantity: 1 }
      payment = pay_with_tags(rental, id: 7023, tags: order_tags(rental, old_id), customer: { email: staff.email },
                                      line_items: [{ title: "TEST locker on #{Rails.env} environment.", price: "20.00",
                                                     quantity: 1 }, cc_line])
      expect(payment).to have_attributes(status: "held", hold_reason: "checkout_void", shopify_draft_order_id: old_id)
    end

    it "reads the checkout tag from tags sent as an array too" do
      payment = pay_with_tags(rental, id: 7020, tags: [" #{tag} ", Payments::ShopifyAdapter.checkout_tag(checkout(rental).id)])
      expect(payment).to have_attributes(status: "held", hold_reason: "checkout_void", shopify_draft_order_id: old_id)
    end

    {
      "another environment's checkout tag" => ->(id) { "makerepo_checkout_#{id}, makerepo_staging_checkout_#{id}" },
      "two different checkout tags" => lambda { |id|
        "#{Payments::ShopifyAdapter.checkout_tag(id)}, #{Payments::ShopifyAdapter.checkout_tag(id + 1)}"
      },
      "the checkout tag of another rental's checkout" => lambda { |_id|
        other = with_draft(create(:locker_rental, :await_payment), "gid://shopify/DraftOrder/35")
        Payments::ShopifyAdapter.checkout_tag(checkout(other, "gid://shopify/DraftOrder/35").id)
      }
    }.each do |label, checkout_tags|
      it "does not take #{label} as the order's checkout, and applies the payment as before" do
        payment = pay_with_tags(rental, id: 7021, tags: "#{tag}, #{instance_exec(checkout(rental).id, &checkout_tags)}")
        expect(payment).to have_attributes(status: "applied", shopify_draft_order_id: nil)
        expect(rental.reload.state).to eq("active")
      end
    end

    it "an order that names neither its checkout nor its draft cannot be told apart, and is applied as before" do
      params = { id: 7011, tags: "#{tag}, other", total_price: "20.00", currency: "CAD", financial_status: "paid",
                 admin_graphql_api_id: "gid://shopify/Order/7011",
                 line_items: [{ title: "TEST locker on #{Rails.env} environment.", price: "20.00", quantity: 1 }],
                 metafields: [{ namespace: "makerepo", key: "locker_db_reference", value: rental.id.to_s }] }
      perform_enqueued_jobs(only: ApplyProcessedOrderJob) { signed_orders_paid(params) }

      expect(LockerPayment.find_by!(shopify_order_id: "7011")).to have_attributes(status: "applied", shopify_draft_order_id: nil)
      expect(rental.reload.state).to eq("active")
      expect(checkout(rental).status).to eq("void")
    end

    it "while held, a new pay link payment for the new term is applied" do
      pay(rental, id: 7006)
      payment = pay(rental, id: 7007, draft: nil)
      expect(payment).to have_attributes(status: "applied")
      expect(rental.reload.state).to eq("active")
    end
  end

  describe "a cancelled rental with a held payment",
    mutant_expression: ["LockerRentalsController#update", "LockerPaymentsController#update"] do
    let(:rental) { create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) } }

    before do
      pay(rental, id: 7002, draft: nil)
      log_in!(staff)
    end

    it "is not sent back to awaiting payment by staff while the payment is held" do
      update_state(rental, "await_payment")
      expect(rental.reload.state).to eq("cancelled")
      expect(flash[:alert]).to include(I18n.t("activerecord.errors.models.locker_rental.attributes.state.held_payment_undecided"))
    end

    it "answers a JSON client with the same refusal" do
      patch locker_rental_path(rental), params: { locker_rental: { state: "await_payment" } }, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["state"]).to include(I18n.t("activerecord.errors.models.locker_rental.attributes.state.held_payment_undecided"))
    end

    it "is sent back to awaiting payment once staff have refunded the payment" do
      payment = LockerPayment.find_by!(shopify_order_id: "7002")
      patch locker_rental_locker_payment_path(rental, payment), params: { resolution: "refunded" }
      update_state(rental, "await_payment")
      expect(rental.reload.state).to eq("await_payment")
    end

    it "words the refusal in French too" do
      expect(I18n.t("activerecord.errors.models.locker_rental.attributes.state.held_payment_undecided", locale: :fr))
        .to start_with("ne peut pas passer à « En attente de paiement » tant qu'un paiement")
      expect(I18n.t("lockers.held_payments.reasons.checkout_void", locale: :fr)).to start_with("Ce paiement a été fait par un lien")
      expect(I18n.t("lockers.held_payments.past_reasons.checkout_void", locale: :fr)).to eq("payé par un lien de paiement retiré")
    end
  end

  describe "renewing an expired rental with a held payment", mutant_expression: "LockerRentalsController#renew" do
    let(:rental) { create(:locker_rental, :active, owned_until: 1.week.ago) }

    before { log_in!(rental.rented_by) }

    %w[renter_ineligible not_activatable rental_cancelled checkout_void].each do |reason|
      it "is refused while a payment is held as #{reason}, and the renter is told why" do
        create(:locker_payment, :held, locker_rental: rental, hold_reason: reason)

        patch renew_locker_rental_path(rental)
        expect(response).to have_http_status(:unprocessable_content)
        expect(flash[:alert]).to include(I18n.t("activerecord.errors.models.locker_rental.attributes.state.held_payment_undecided"))
        expect(rental.reload.state).to eq("active")
      end
    end

    it "tells a French-speaking renter in French" do
      create(:locker_payment, :held, locker_rental: rental)

      patch renew_locker_rental_path(rental, locale: "fr")
      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to include(
        I18n.t("activerecord.errors.models.locker_rental.attributes.state.held_payment_undecided", locale: :fr)
      )
    end

    it "goes ahead while the only held payment is a duplicate of an earlier one (already_paid)" do
      create(:locker_payment, :held, locker_rental: rental, hold_reason: "already_paid")

      patch renew_locker_rental_path(rental)
      expect(rental.reload.state).to eq("await_payment")
    end
  end

  describe "a rental that leaves awaiting payment", mutant_expression: "LockerRentalsController#update" do
    let(:rental) { with_draft(create(:locker_rental, :await_payment)) }

    before { log_in!(staff) }

    it "voids its open checkout and removes the draft when staff send it back to review" do
      update_state(rental, "reviewing")
      expect(rental.reload).to have_attributes(state: "reviewing", shopify_draft_order_id: nil)
      expect(checkout(rental)).to have_attributes(status: "void", cleanup_status: "deleted")
      expect(fake.deleted_ids).to eq([old_id])
      expect(flash[:notice]).to eq(I18n.t("lockers.flash.rental_updated"))
    end

    it "holds a payment still made through the voided checkout instead of activating without review" do
      fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }]
      update_state(rental, "reviewing")
      expect(flash[:notice]).to eq(I18n.t("lockers.flash.rental_updated_old_link_pending"))

      payment = pay(rental, id: 7009)
      expect(payment).to have_attributes(status: "held", hold_reason: "checkout_void")
      expect(rental.reload.state).to eq("reviewing")
      update_state(rental, "await_payment")
      expect(rental.reload.state).to eq("reviewing")
    end

    it "voids its open checkout when staff assign it active" do
      update_state(rental, "active")
      expect(rental.reload.state).to eq("active")
      expect(checkout(rental)).to have_attributes(status: "void", cleanup_status: "deleted")
    end

    it "voids its open checkout when it is cancelled, and the cleanup records the draft gone" do
      update_state(rental, "cancelled")
      expect(fake.deleted_ids).to eq([old_id])
      expect(checkout(rental)).to have_attributes(status: "void", cleanup_status: "pending")
      fake.missing_ids << old_id # deleted by the cancel
      travel PaymentCheckout::CLEANUP_LEASE
      LockerVoidedDraftCleanupJob.perform_now
      expect(checkout(rental).cleanup_status).to eq("gone")
    end

    it "voids a claim with no draft yet" do
      claimed = create(:locker_rental, :await_payment)
      claim = PaymentCheckout.create!(reference: claimed, provider: "shopify", term: claimed.owned_until.to_date)
      update_state(claimed, "reviewing")
      expect(claim.reload).to have_attributes(status: "void", cleanup_status: nil)
    end
  end

  it "a held payment whose order named no draft, settled by an assignment, pays the stored draft's checkout" do
    rental = with_draft(create(:locker_rental, :await_payment))
    rental.rented_by.deactivate!
    payment = pay(rental, id: 7010, draft: nil)
    expect(checkout(rental).status).to eq("open")
    rental.rented_by.reload.reactivate!
    log_in!(staff)

    update_state(rental, "active")
    expect(payment.reload.status).to eq("applied")
    expect(checkout(rental)).to have_attributes(status: "paid", cleanup_status: nil)
  end

  it "a held payment settled later pays only the checkout of the draft it was paid through, never the stored one" do
    rental = with_draft(create(:locker_rental, :await_payment))
    rental.rented_by.deactivate!
    payment = pay(rental, id: 7003)
    expect(payment).to have_attributes(status: "held", hold_reason: "renter_ineligible")
    expect(checkout(rental).status).to eq("paid") # the money arrived through it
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
    expect(checkout(rental, newer).status).to eq("open")
    expect(checkout(rental).status).to eq("paid")
  end

  it "a payment held because the rental was cancelled pays its checkout, which stays paid when staff assign the rental" do
    rental = with_draft(create(:locker_rental, :await_payment))
    log_in!(staff)
    fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }]
    update_state(rental, "cancelled")
    payment = pay(rental, id: 7012)
    expect(payment).to have_attributes(status: "held", hold_reason: "rental_cancelled")
    expect(checkout(rental)).to have_attributes(status: "paid", cleanup_status: "paid")

    update_state(rental, "active")
    expect(rental.reload.state).to eq("active")
    expect(checkout(rental).status).to eq("paid")
    expect(payment.reload.status).to eq("held") # refunded or dismissed by staff, never applied by the assignment
  end

  describe "the pay link while a payment for the rental is held",
    mutant_expression: ["LockerRentalsController#show", "LockerPaymentsController#update"] do
    let(:rental) { with_draft(create(:locker_rental, :await_payment)) }

    def page_for(user)
      log_in!(user)
      get locker_rental_path(rental)
      expect(response).to have_http_status(:ok)
    end

    it "is not served again, and no new claim or draft is made, once the renter's held payment is cured" do
      rental.rented_by.deactivate!
      payment = pay(rental, id: 7014)
      expect(payment).to have_attributes(status: "held", hold_reason: "renter_ineligible")
      expect(checkout(rental).status).to eq("paid")
      rental.rented_by.reload.reactivate!

      page_for(rental.rented_by)
      expect(response.body).to include("locker-payment-processing")
      expect(fake.created_ids).to be_empty
      expect(PaymentCheckout.where(reference: rental).pluck(:provider_id, :status)).to eq([[old_id, "paid"]])
    end

    %w[not_activatable checkout_void rental_cancelled].each do |reason|
      it "says the payment is being processed and claims nothing while one is held as #{reason}" do
        create(:locker_payment, :held, locker_rental: rental, hold_reason: reason)
        rental.payment_checkouts.update_all(status: "paid")

        expect(rental.reload.checkout_link).to be_nil
        expect(rental.checkout_state).to eq(:processing)
        expect(fake.created_ids).to be_empty
        expect(PaymentCheckout.where(reference: rental).count).to eq(1)
      end
    end

    it "still serves the link while the only held payment is a duplicate (already_paid)" do
      create(:locker_payment, :held, locker_rental: rental, hold_reason: "already_paid")

      expect(rental.checkout_link).to eq(fake.invoice_url)
      expect(rental.checkout_state).to eq(:link)
    end

    it "a payment held while the draft is being made leaves the claim void and the new draft removed" do
      rental.payment_checkouts.update_all(status: "paid")
      fake.on_query = lambda do |query, _|
        create(:locker_payment, :held, locker_rental: rental, hold_reason: "not_activatable") if query.include?("draftOrderCreate")
      end

      expect(rental.checkout_link).to be_nil
      expect(rental.checkout_state).to eq(:processing)
      expect(fake.deleted_ids).to eq(["gid://shopify/DraftOrder/32"])
      expect(PaymentCheckout.where(reference: rental, provider_id: nil).pluck(:status)).to eq(%w[void])
    end

    it "the renter whose payment was held while the draft was being made sees it being processed" do
      rental.payment_checkouts.update_all(status: "paid")
      fake.on_query = lambda do |query, _|
        create(:locker_payment, :held, locker_rental: rental, hold_reason: "not_activatable") if query.include?("draftOrderCreate")
      end

      page_for(rental.rented_by)
      expect(response.body).to include("locker-payment-processing")
      expect(response.body).not_to include(fake.invoice_url)
    end

    %w[refunded dismissed].each do |resolution|
      it "serves a pay link again, from a new claim and draft, once staff have #{resolution} the held payment" do
        rental.rented_by.deactivate!
        payment = pay(rental, id: 7015)
        rental.rented_by.reload.reactivate!
        log_in!(staff)
        patch locker_rental_locker_payment_path(rental, payment), params: { resolution: resolution }
        expect(payment.reload.status).to eq(resolution)

        page_for(rental.rented_by)
        expect(response.body).to include(fake.invoice_url)
        expect(fake.created_ids).to eq(["gid://shopify/DraftOrder/32"])
        expect(PaymentCheckout.where(reference: rental).order(:id).pluck(:provider_id, :status))
          .to eq([[old_id, "paid"], ["gid://shopify/DraftOrder/32", "open"]])
      end
    end

    # Pinned as it is: the newer open draft is hidden from the page while the old draft's payment is held, but Shopify
    # still lets it be paid until the rental leaves awaiting payment. Paying it is the rental's own payment: applied
    # once, and the earlier one stays held for staff to refund.
    it "a newer open draft paid while an old voided draft's payment is held is applied once; the old one stays held" do
      newer = "gid://shopify/DraftOrder/34"
      PaymentCheckout.create!(reference: rental, provider: "shopify", provider_id: "gid://shopify/DraftOrder/30",
                              status: :void, term: rental.owned_until.to_date)
      held = pay(rental, id: 7016, draft: "gid://shopify/DraftOrder/30")
      expect(held).to have_attributes(status: "held", hold_reason: "checkout_void")
      LockerRental.transaction do
        rental.update_column(:shopify_draft_order_id, newer)
        rental.open_checkout_record(newer)
      end
      expect(rental.reload.checkout_link).to be_nil # hidden while the payment is held

      applied = pay(rental, id: 7017, draft: newer)
      expect(applied).to have_attributes(status: "applied", hold_reason: nil, shopify_draft_order_id: newer)
      expect(held.reload).to have_attributes(status: "held", hold_reason: "checkout_void")
      expect(rental.reload).to have_attributes(state: "active", paid_at: be_present)
      expect(checkout(rental, newer).status).to eq("paid")
      expect(LockerPayment.where(locker_rental: rental).pluck(:status).sort).to eq(%w[applied held])
      expect(PaymentLedgerEntry.where(provider_ref: %w[7016 7017]).count).to eq(2)
    end
  end

  it "a payment made just before staff moved the rental, delivered after, is held and its money recorded" do
    rental = with_draft(create(:locker_rental, :await_payment))
    fake.draft_statuses[old_id] = "COMPLETED" # paid at Shopify; the webhook has not arrived yet
    log_in!(staff)
    update_state(rental, "reviewing")
    expect(checkout(rental)).to have_attributes(status: "paid", cleanup_status: "paid")
    expect(fake.deleted_ids).to be_empty

    payment = pay(rental, id: 7013)
    expect(payment).to have_attributes(status: "held", hold_reason: "checkout_void", shopify_draft_order_id: old_id)
    expect(payment.ledger_entry).to have_attributes(kind: "payment", amount: BigDecimal("20.00"))
    expect(rental.reload.state).to eq("reviewing")
    expect(LockerRental.with_held_payment).to include(rental)
  end

  it "a payment through a voided checkout's draft pays the checkout at once, so the cleanup has nothing left to report" do
    rental = with_draft(create(:locker_rental, :active, owned_until: 1.week.ago))
    fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }]
    log_in!(staff)
    update_state(rental, "await_payment")
    pay(rental, id: 7004)
    fake.draft_statuses[old_id] = "COMPLETED"
    reports.clear
    fake.calls.clear

    travel PaymentCheckout::CLEANUP_LEASE
    LockerVoidedDraftCleanupJob.perform_now
    expect(checkout(rental)).to have_attributes(status: "paid", cleanup_status: "paid")
    expect(fake.calls).to be_empty
    expect(LockerPayment.find_by!(shopify_order_id: "7004")).to have_attributes(status: "held", hold_reason: "checkout_void")
    expect(reports.map(&:first).map(&:message)).not_to include(LockerRental::VoidedDraftCleanup::PAID_MESSAGE)
  end
end
