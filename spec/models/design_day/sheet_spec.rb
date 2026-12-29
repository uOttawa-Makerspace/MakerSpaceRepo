# frozen_string_literal: true

require "rails_helper"

RSpec.describe DesignDay::Sheet, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:cache) { ActiveSupport::Cache::MemoryStore.new }
  let(:source) { instance_double(DesignDay::SheetSource) }
  let(:tabs) { { "DD1" => [["Category"]], "Other DD1" => [["Role"]] } }

  def sheet(key = "SHEET1") = described_class.new(key, cache: cache, source: source)

  around do |example|
    ENV["GOOGLE_SHEETS_API_KEY"] = "test-key"
    example.run
  ensure
    ENV.delete("GOOGLE_SHEETS_API_KEY")
  end

  before { freeze_time }

  it "has no copy, and does not ask Google, without an API key" do
    ENV.delete("GOOGLE_SHEETS_API_KEY")
    allow(source).to receive(:tabs)
    expect(sheet.copy).to be_nil
    expect(source).not_to have_received(:tabs)
  end

  it "treats a copy whose time cannot be read as stale" do
    allow(source).to receive(:tabs).and_return(tabs)
    cache.write(%w[design_day_sheet SHEET1], { "fetched_at" => "not a time", "tabs" => {} })
    expect(sheet.copy).to eq("fetched_at" => Time.current.iso8601, "tabs" => tabs)
  end

  [["a string", "garbage"], ["an array", []], ["a hash with no time", { "tabs" => {} }],
   ["a hash with an empty time", { "fetched_at" => "", "tabs" => {} }],
   ["a hash with a nil time", { "fetched_at" => nil, "tabs" => {} }]].each do |name, stored|
    it "treats a cached #{name} as stale" do
      allow(source).to receive(:tabs).and_return(tabs)
      cache.write(%w[design_day_sheet SHEET1], stored)
      expect(sheet.copy).to eq("fetched_at" => Time.current.iso8601, "tabs" => tabs)
      expect(source).to have_received(:tabs).once
    end
  end

  it "serves a copy fetched less than a minute ago without asking Google" do
    allow(source).to receive(:tabs)
    kept = { "fetched_at" => 30.seconds.ago.iso8601, "tabs" => tabs }
    cache.write(%w[design_day_sheet SHEET1], kept)
    expect(sheet.copy).to eq(kept)
    expect(source).not_to have_received(:tabs)
  end

  context "when Google refuses the key or does not have the sheet" do
    let(:source) { DesignDay::SheetSource.new }
    let(:batch) { %r{\Ahttps://sheets\.googleapis\.com/v4/spreadsheets/SHEET1/values:batchGet} }

    [[400, { "error" => { "code" => 400, "message" => "API key not valid. Please pass a valid API key." } }],
     [404, { "error" => { "code" => 404, "message" => "Requested entity was not found." } }],
     [400, nil], [400, []], [400, "Bad Request"], [400, { "error" => "Bad Request" }]]
      .each do |code, error_body|
      it "keeps the previous copy and reports the error (#{code}, #{error_body.to_json})" do
        ranges = described_class::TABS.map { |tab| { "range" => "'#{tab}'!A1", "values" => [[tab]] } }
        stub_request(:get, batch).to_return(status: 200, body: { "valueRanges" => ranges }.to_json)
        first = sheet.copy
        travel 61.seconds
        stub_request(:get, %r{\Ahttps://sheets\.googleapis\.com/})
          .to_return(status: code, body: error_body.to_json)
        expect(Rails.error).to receive(:report).with(an_instance_of(DesignDay::SheetSource::Error), anything)
        expect(sheet.copy).to eq(first)
        expect(first["tabs"].keys).to eq(described_class::TABS)
      end
    end
  end

  it "asks Google once for every read in a minute, then once more" do
    allow(source).to receive(:tabs).and_return(tabs)
    copies = Array.new(5) { sheet.copy }
    expect(copies.uniq).to eq([{ "fetched_at" => Time.current.iso8601, "tabs" => tabs }])
    expect(source).to have_received(:tabs).with("SHEET1", described_class::TABS).once
    travel 61.seconds
    sheet.copy
    expect(source).to have_received(:tabs).twice
  end

  it "keeps serving the last copy, and reports the error, when Google cannot be read" do
    allow(source).to receive(:tabs).and_return(tabs)
    first = sheet.copy
    travel 61.seconds
    allow(source).to receive(:tabs).and_raise(DesignDay::SheetSource::Error, "Sheets answered 500")
    expect(Rails.error).to receive(:report)
      .with(an_instance_of(DesignDay::SheetSource::Error), hash_including(handled: true))
    expect(sheet.copy).to eq(first)
    # Google is not asked again until the claim on the refresh runs out.
    travel 5.seconds
    expect(sheet.copy).to eq(first)
    expect(source).to have_received(:tabs).twice
  end

  it "serves the copy it has while another request is asking Google" do
    allow(source).to receive(:tabs).and_return(tabs)
    first = sheet.copy
    travel 61.seconds
    cache.write(["design_day_sheet", "SHEET1", "refresh"], true, expires_in: 20.seconds)
    expect(sheet.copy).to eq(first)
    expect(source).to have_received(:tabs).once
  end

  it "has no copy when Google cannot be read and none was kept" do
    allow(source).to receive(:tabs).and_raise(DesignDay::SheetSource::Error, "Sheets could not be read")
    allow(Rails.error).to receive(:report)
    expect(sheet.copy).to be_nil
  end

  it "keeps a separate copy for another sheet" do
    allow(source).to receive(:tabs).and_return(tabs)
    sheet("SHEET1").copy
    sheet("SHEET2").copy
    expect(source).to have_received(:tabs).with("SHEET2", described_class::TABS).once
  end

  describe "#cached_at" do
    it "is the time the cached copy was fetched, without asking Google" do
      allow(source).to receive(:tabs)
      cache.write(%w[design_day_sheet SHEET1], { "fetched_at" => 5.minutes.ago.iso8601, "tabs" => {} })

      expect(sheet.cached_at).to eq(5.minutes.ago.change(usec: 0))
      expect(source).not_to have_received(:tabs)
    end

    it "is nil without a copy, or when the copy's time cannot be read" do
      expect(sheet.cached_at).to be_nil
      cache.write(%w[design_day_sheet SHEET1], { "fetched_at" => "not a time" })
      expect(sheet.cached_at).to be_nil
      cache.write(%w[design_day_sheet SHEET1], "garbage")
      expect(sheet.cached_at).to be_nil
    end
  end

  it "is configured only by a sheet id, not a link or a blank" do
    expect(sheet("1AbC-d_9")).to be_configured
    expect(sheet("")).not_to be_configured
    expect(sheet("https://docs.google.com/spreadsheets/d/x/edit")).not_to be_configured
  end

  it "is the sheet of the current design day, and none without one" do
    DesignDay.unscoped.delete_all
    expect(described_class.current).not_to be_configured
    create(:design_day, sheet_key: "SHEETNOW")
    expect(described_class.current.sheet_key).to eq("SHEETNOW")
  ensure
    DesignDay.unscoped.find_each(&:destroy)
  end
end
