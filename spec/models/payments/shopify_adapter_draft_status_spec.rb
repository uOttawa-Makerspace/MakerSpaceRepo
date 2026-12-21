# frozen_string_literal: true

require "rails_helper"

# What each Shopify DraftOrderStatus means to the app.
RSpec.describe Payments::ShopifyAdapter::DraftStatus do
  statuses = %w[OPEN INVOICE_SENT COMPLETED SOMETHING_NEW]

  it "reads only COMPLETED as paid" do
    expect(statuses.index_with { |s| described_class.paid?({ "status" => s }) })
      .to eq("OPEN" => false, "INVOICE_SENT" => false, "COMPLETED" => true, "SOMETHING_NEW" => false)
  end

  it "reads only OPEN and INVOICE_SENT as payable" do
    expect(statuses.index_with { |s| described_class.payable?({ "status" => s }) })
      .to eq("OPEN" => true, "INVOICE_SENT" => true, "COMPLETED" => false, "SOMETHING_NEW" => false)
  end

  it "reads a draft without a status as neither" do
    expect([described_class.paid?({}), described_class.payable?({})]).to eq([false, false])
  end
end
