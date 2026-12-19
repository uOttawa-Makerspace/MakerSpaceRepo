# frozen_string_literal: true

require "rails_helper"

# The CC Money part of applying a paid order: the report for an order without an email, and the claim mail of a
# buyer who is not a user (amount, and sent only after the commit). apply_processed_order_job_spec.rb covers the
# credits themselves. No Shopify call is made: CC orders carry no reference.
RSpec.describe ShopOrderApplier::CcMoneyHandler do
  include ShopOrderApplierSpecHelpers
  include ActiveJob::TestHelper

  let!(:reports) { capture_reports }

  before do
    block_external_http!
    ActionMailer::Base.deliveries.clear
  end

  def cc_order(email:, quantity: 3)
    { id: 7201, customer: { email: email },
      line_items: [{ product_id: Payments::ShopifyAdapter::Order::CC_PRODUCT_ID, quantity: quantity }] }
  end

  it "reports an order for the CC product without a customer email, and credits nothing" do
    order = apply_order(cc_order(email: ""))

    expect(order.status).to eq("applied")
    expect(reports.map { |error, context| [error.class, error.message, context] })
      .to eq([[ShopOrderApplier::UnresolvedCcOrder, "CC order 7201 has the CC product but no customer email",
               { shopify_order_id: "7201" }]])
    expect(CcMoney.count).to eq(0)
  end

  it "mails a buyer who is not a user the amount bought" do
    perform_enqueued_jobs { apply_order(cc_order(email: "buyer@example.test", quantity: 3)) }

    expect(ActionMailer::Base.deliveries.sole.body.encoded).to include("<b>30 CCs</b>")
  end

  it "keeps the order applied and reports a claim mail that fails after the commit" do
    allow(MsrMailer).to receive(:send_cc_money_email).and_raise(ActiveRecord::ConnectionNotEstablished, "queue down")

    order = apply_order(cc_order(email: "buyer@example.test"))

    expect(order.status).to eq("applied")
    expect(CcMoney.where(linked: false).count).to eq(1)
    expect(reports.map(&:last)).to eq([{ shopify_order_id: "7201", side_effect: "cc_claim_mail",
                                         error_class: "ActiveRecord::ConnectionNotEstablished" }])
  end
end
