# frozen_string_literal: true

require "rails_helper"

# Contract: doc/api/v1/design_day.md (GET /api/v1/design_day/sheet)
RSpec.describe "GET /api/v1/design_day/sheet", type: :request,
                                               mutant_expression: "Api::V1::DesignDaySheetsController*" do
  let(:cache) { ActiveSupport::Cache::MemoryStore.new }
  let(:tabs) { DesignDay::Sheet::TABS }
  let(:batch_url) do
    ranges = tabs.map { |tab| "ranges=#{ERB::Util.url_encode("'#{tab}'")}" }.join("&")
    "https://sheets.googleapis.com/v4/spreadsheets/SHEET1/values:batchGet?#{ranges}&key=test-key"
  end
  let(:value_ranges) { tabs.map { |tab| { "range" => "'#{tab}'!A1:B2", "values" => [[tab, "cell"]] } } }

  def body = response.parsed_body

  around do |example|
    ENV["GOOGLE_SHEETS_API_KEY"] = "test-key"
    example.run
  ensure
    ENV.delete("GOOGLE_SHEETS_API_KEY")
  end

  before do
    allow(Rails).to receive(:cache).and_return(cache)
    create(:design_day, sheet_key: "SHEET1")
    freeze_time
  end

  after { DesignDay.unscoped.find_each(&:destroy) }

  it "answers every tab, read from Google once for all the requests in a minute" do
    google = stub_request(:get, batch_url).to_return(status: 200, body: { "valueRanges" => value_ranges }.to_json)
    3.times { get "/api/v1/design_day/sheet" }
    expect(response).to have_http_status(:ok)
    expect(response.headers["Set-Cookie"]).to be_nil
    expect(response.headers["Cache-Control"]).to eq("no-store")
    expect(body).to eq("fetched_at" => Time.current.iso8601, "tabs" => tabs.index_with { |tab| [[tab, "cell"]] })
    expect(google).to have_been_requested.once
  end

  it "answers the last copy when Google fails, and 503 when there is none" do
    stub_request(:get, batch_url).to_return(status: 500, body: "")
    get "/api/v1/design_day/sheet"
    expect(response).to have_http_status(:service_unavailable)
    expect(body.dig("error", "code")).to eq("sheet_unavailable")

    travel 21.seconds
    stub_request(:get, batch_url).to_return(status: 200, body: { "valueRanges" => value_ranges }.to_json)
    get "/api/v1/design_day/sheet"
    copy = body
    travel 61.seconds
    stub_request(:get, batch_url).to_return(status: 500, body: "")
    get "/api/v1/design_day/sheet"
    expect(response).to have_http_status(:ok)
    expect(body).to eq(copy)
  end

  it "answers 503 without asking Google when no API key is set" do
    ENV.delete("GOOGLE_SHEETS_API_KEY")
    get "/api/v1/design_day/sheet"
    expect(response).to have_http_status(:service_unavailable)
    expect(body.dig("error", "code")).to eq("sheet_unavailable")
    expect(a_request(:get, %r{\Ahttps://sheets\.googleapis\.com/})).not_to have_been_made
  end

  it "answers 404 when the design day has no sheet id" do
    DesignDay.first.update!(sheet_key: "")
    get "/api/v1/design_day/sheet"
    expect(response).to have_http_status(:not_found)
    expect(a_request(:get, %r{\Ahttps://sheets\.googleapis\.com/})).not_to have_been_made
  end

  it "allows 600 requests a minute per address, then answers 429" do
    stub_request(:get, batch_url).to_return(status: 200, body: { "valueRanges" => value_ranges }.to_json)
    counts = Hash.new(599)
    allow(RateLimitCounter).to receive(:increment) { |key, *| counts[key] += 1 }
    get "/api/v1/design_day/sheet", env: { "REMOTE_ADDR" => "10.0.0.1" }
    expect(response).to have_http_status(:ok)
    get "/api/v1/design_day/sheet", env: { "REMOTE_ADDR" => "10.0.0.1" }
    expect(response).to have_http_status(:too_many_requests)
    expect(body.dig("error", "code")).to eq("rate_limited")
    get "/api/v1/design_day/sheet", env: { "REMOTE_ADDR" => "10.0.0.2" }
    expect(response).to have_http_status(:ok)
  end

  describe "CORS" do
    before { stub_request(:get, batch_url).to_return(status: 200, body: { "valueRanges" => value_ranges }.to_json) }

    it "answers the Design Day origins, without credentials" do
      ["https://designday.makerepo.com", "https://feature-x.design-day-react.pages.dev"].each do |origin|
        get "/api/v1/design_day/sheet", headers: { "Origin" => origin }
        expect(response.headers["Access-Control-Allow-Origin"]).to eq(origin)
        expect(response.headers).not_to have_key("Access-Control-Allow-Credentials")
      end
    end

    it "sends no CORS headers to the staff app or any other origin" do
      ["https://app.makerepo.com", "https://evil.example"].each do |origin|
        get "/api/v1/design_day/sheet", headers: { "Origin" => origin }
        expect(response.headers).not_to have_key("Access-Control-Allow-Origin"), origin
      end
    end
  end
end
