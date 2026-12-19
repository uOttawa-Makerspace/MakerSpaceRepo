# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "shop_orders:audit_unapplied" do
  let(:task) { Rake::Task["shop_orders:audit_unapplied"] }

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("shop_orders:audit_unapplied")
    task.reenable
    prime_shopify_context!
  end

  def listing_since
    seen = []
    stub_request(:post, shopify_graphql_url)
      .with { |req| seen << JSON.parse(req.body).dig("variables", "query") }
      .to_return(status: 200, headers: ShopifyHttpHelpers::JSON_HEADERS,
                 body: { "data" => { "orders" => { "nodes" => [], "pageInfo" => { "hasNextPage" => false } } } }.to_json)
    seen
  end

  def run_task(*args)
    out = StringIO.new
    original = $stdout
    $stdout = out
    status = nil
    begin
      task.invoke(*args)
    rescue SystemExit => e
      status = e.status
    end
    [out.string, status]
  ensure
    $stdout = original
  end

  it "audits the paid orders since 2025-09-01 by default" do
    seen = listing_since

    out, status = run_task

    expect(status).to be_nil
    expect(seen).to eq(["(financial_status:paid OR financial_status:partially_refunded) processed_at:>='2025-09-01T04:00:00Z'"])
    expect(out).to include("paid and partially refunded orders processed since 2025-09-01 (cash orders fulfilled", "membership: 0 checked, 0 not recorded")
  end

  it "audits from the date given" do
    seen = listing_since

    run_task("2026-01-15")

    expect(seen).to eq(["(financial_status:paid OR financial_status:partially_refunded) processed_at:>='2026-01-15T05:00:00Z'"])
  end

  it "stops with the usage, asking Shopify nothing, for an argument that is not a date" do
    seen = listing_since

    expect { run_task("last-month") }.to output(/usage: rake shop_orders:audit_unapplied\[YYYY-MM-DD\]/).to_stderr
    expect(seen).to be_empty
  end
end
