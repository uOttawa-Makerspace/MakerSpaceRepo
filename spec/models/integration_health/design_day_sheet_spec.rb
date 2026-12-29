# frozen_string_literal: true

require "rails_helper"

RSpec.describe IntegrationHealth::DesignDaySheet, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  before { travel_to(Time.zone.parse("2026-11-18 12:00")) }

  let(:cache) { ActiveSupport::Cache::MemoryStore.new }
  # The source is never asked: a call would fail the spec.
  let(:source) { instance_double(DesignDay::SheetSource) }

  def check(key: "SHEET1", api_key: true)
    described_class.new(sheet: DesignDay::Sheet.new(key, cache:, source:), api_key:)
  end

  it "is not configured without a Google Sheets API key" do
    expect(check(api_key: false).status).to eq(IntegrationHealth.off(:api_key_missing))
  end

  it "is not configured without a sheet on the current design day" do
    expect(check(key: nil).status).to eq(IntegrationHealth.off(:sheet_missing))
  end

  it "needs a look with no cached copy" do
    expect(check.status).to eq(IntegrationHealth.warning(:no_copy))
  end

  it "works with a cached copy, and reads when it was fetched" do
    cache.write(%w[design_day_sheet SHEET1], { "fetched_at" => 10.minutes.ago.iso8601, "tabs" => {} })

    expect(check.status).to eq(IntegrationHealth.ok(:copied))
    expect(check.facts).to eq(api_key: true, sheet: true, copy_fetched: 10.minutes.ago)
  end

  it "reads the current design day's sheet and the API key setting by default" do
    expect(described_class.new.facts).to eq(api_key: DesignDay::SheetSource.configured?, sheet: false,
                                            copy_fetched: nil)
  end
end
