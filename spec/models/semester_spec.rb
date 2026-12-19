# frozen_string_literal: true

require "rails_helper"

RSpec.describe Semester do
  include ActiveSupport::Testing::TimeHelpers

  describe ".containing" do
    {
      Date.new(2026, 1, 1) => ["winter", "2026-01-01", "2026-04-30"],
      Date.new(2026, 4, 30) => ["winter", "2026-01-01", "2026-04-30"],
      Date.new(2026, 5, 1) => ["summer", "2026-05-01", "2026-08-31"],
      Date.new(2026, 8, 31) => ["summer", "2026-05-01", "2026-08-31"],
      Date.new(2026, 9, 1) => ["fall", "2026-09-01", "2026-12-31"],
      Date.new(2026, 12, 31) => ["fall", "2026-09-01", "2026-12-31"]
    }.each do |date, (term, first, last)|
      it "puts #{date} in #{term}, #{first} to #{last}" do
        semester = described_class.containing(date)
        expect([semester.term, semester.year]).to eq([term, 2026])
        expect([semester.first_day.iso8601, semester.last_day.iso8601]).to eq([first, last])
      end
    end
  end

  describe ".current" do
    it "reads the Toronto calendar day: late on 31 December is still fall" do
      travel_to(Time.zone.local(2026, 12, 31, 22)) do # 03:00 UTC on 1 January
        expect([described_class.current.term, described_class.current.year]).to eq(["fall", 2026])
      end
    end

    it "is winter of the new year from midnight Toronto on 1 January" do
      travel_to(Time.zone.local(2027, 1, 1)) do
        expect([described_class.current.term, described_class.current.year]).to eq(["winter", 2027])
      end
    end
  end

  it "refuses an unknown term" do
    expect { described_class.new("spring", 2026) }.to raise_error(KeyError)
  end

  describe "#end_of_term" do
    # Winter and summer end under daylight time, fall under standard time.
    {
      "winter" => "2026-04-30T23:59:59.999999999-04:00",
      "summer" => "2026-08-31T23:59:59.999999999-04:00",
      "fall" => "2026-12-31T23:59:59.999999999-05:00"
    }.each do |term, term_end|
      it "for #{term} is the end of the last day in Toronto, #{term_end}" do
        value = described_class.new(term, 2026).end_of_term
        expect(value.time_zone).to eq(Time.zone)
        expect(value.iso8601(9)).to eq(term_end)
      end
    end
  end
end
