# frozen_string_literal: true

require "rails_helper"

RSpec.describe DesignDay::SheetSource, type: :model do
  subject(:source) { described_class.new }

  let(:base) { "https://sheets.googleapis.com/v4/spreadsheets/SHEET1" }

  around do |example|
    ENV["GOOGLE_SHEETS_API_KEY"] = "test-key"
    example.run
  ensure
    ENV.delete("GOOGLE_SHEETS_API_KEY")
  end

  def batch_url(*tabs)
    ranges = tabs.map { |tab| "ranges=#{ERB::Util.url_encode("'#{tab}'")}" }.join("&")
    "#{base}/values:batchGet?#{ranges}&key=test-key"
  end

  def tab_url(tab)
    "#{base}/values/#{ERB::Util.url_encode("'#{tab}'")}?key=test-key"
  end

  def google_error(code, message)
    { status: code, body: { "error" => { "code" => code, "message" => message } }.to_json }
  end

  def range(tab, values = nil)
    { "range" => "'#{tab}'!A1:F9", "values" => values }.compact
  end

  it "reads every tab in one request, keyed by name, with an empty tab as no rows" do
    stub = stub_request(:get, batch_url("DD1", "Other DD1"))
           .to_return(status: 200, body: { "valueRanges" => [range("DD1", [%w[a b]]), range("Other DD1")] }.to_json)
    expect(source.tabs("SHEET1", ["DD1", "Other DD1"])).to eq("DD1" => [%w[a b]], "Other DD1" => [])
    expect(stub).to have_been_requested.once
  end

  it "asks for each tab alone when one is missing, and leaves the missing one out" do
    stub_request(:get, batch_url("DD1", "DD2")).to_return(google_error(400, "Unable to parse range: 'DD2'"))
    stub_request(:get, tab_url("DD1")).to_return(status: 200, body: { "values" => [["x"]] }.to_json)
    stub_request(:get, tab_url("DD2")).to_return(google_error(400, "Unable to parse range: 'DD2'"))
    expect(source.tabs("SHEET1", %w[DD1 DD2])).to eq("DD1" => [["x"]])
  end

  it "raises an Error when the sheet has none of the tabs" do
    stub_request(:get, batch_url("DD1", "DD2")).to_return(google_error(400, "Unable to parse range: 'DD1'"))
    stub_request(:get, tab_url("DD1")).to_return(google_error(400, "Unable to parse range: 'DD1'"))
    stub_request(:get, tab_url("DD2")).to_return(google_error(400, "Unable to parse range: 'DD2'"))
    expect { source.tabs("SHEET1", %w[DD1 DD2]) }.to raise_error(described_class::Error, /none of the tabs/)
  end

  {
    "a key Google refuses (400)" => [400, "API key not valid. Please pass a valid API key."],
    "a sheet Google does not have (404)" => [404, "Requested entity was not found."]
  }.each do |what, (code, message)|
    it "raises an Error on #{what}, without asking for each tab" do
      stub_request(:get, batch_url("DD1", "DD2")).to_return(google_error(code, message))
      expect { source.tabs("SHEET1", %w[DD1 DD2]) }.to raise_error(described_class::Error, /answered #{code}/)
      expect(a_request(:get, tab_url("DD1"))).not_to have_been_made
    end
  end

  it "quotes a tab name that holds an apostrophe" do
    stub_request(:get, "#{base}/values:batchGet?ranges=#{ERB::Util.url_encode("'Day''s'")}&key=test-key")
      .to_return(status: 200, body: { "valueRanges" => [range("Day's", [["y"]])] }.to_json)
    expect(source.tabs("SHEET1", ["Day's"])).to eq("Day's" => [["y"]])
  end

  {
    "a server error" => ->(stub) { stub.to_return(status: 500, body: "") },
    "a quota refusal" => ->(stub) { stub.to_return(status: 429, body: "") },
    "a timeout" => ->(stub) { stub.to_timeout },
    "a body that is not JSON" => ->(stub) { stub.to_return(status: 200, body: "<html>") },
    "fewer ranges than tabs" => ->(stub) { stub.to_return(status: 200, body: { "valueRanges" => [] }.to_json) }
  }.each do |what, answer|
    it "raises an Error, without the key in its message, on #{what}" do
      answer.call(stub_request(:get, batch_url("DD1")))
      expect { source.tabs("SHEET1", ["DD1"]) }.to raise_error(described_class::Error) { |e|
        expect(e.message).not_to include("test-key")
      }
    end
  end

  it "is configured by the GOOGLE_SHEETS_API_KEY variable when the credentials have no key" do
    expect(described_class).to be_configured
    ENV.delete("GOOGLE_SHEETS_API_KEY")
    expect(described_class).not_to be_configured
  end
end
