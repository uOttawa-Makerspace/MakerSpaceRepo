# frozen_string_literal: true

require "rails_helper"

RSpec.describe Workshop, type: :model, mutant_expression: "Workshop*" do
  include ActiveSupport::Testing::TimeHelpers

  let(:now) { Time.zone.local(2026, 3, 10, 12, 0, 0) }

  around do |example|
    if example.metadata[:own_clock]
      example.run
    else
      travel_to(now) { example.run }
    end
  end

  before do
    allow(Rails.error).to receive(:report)
    allow(Rails.logger).to receive(:warn)
  end

  def event(name, at, **extra) = { "name" => name, "startTime" => at.to_i * 1000 }.merge(extra)

  it "reads name, start, link and picture of an event" do
    result = described_class.upcoming([event("A", now + 1.day, "link" => "https://a.test/e", "picture" => "https://a.test/p.png")])

    expect(result).to eq([described_class.new(name: "A", starts_at: now + 1.day, link: "https://a.test/e",
                                              picture: "https://a.test/p.png")])
  end

  it "truncates the start to whole seconds from milliseconds" do
    result = described_class.upcoming([{ "name" => "A", "startTime" => (now + 1.day).to_i * 1000 + 999 }])
    expect(result.first.starts_at).to eq(now + 1.day)
  end

  it "keeps an event starting exactly now and leaves out one that started a second ago" do
    names = described_class.upcoming([event("past", now - 1.second), event("now", now)]).map(&:name)
    expect(names).to eq(["now"])
  end

  it "keeps the name nil for an event without a name" do
    result = described_class.upcoming([{ "startTime" => (now + 1.day).to_i * 1000 }])
    expect(result.map(&:name)).to eq([nil])
  end

  it "truncates the fractional seconds of a decimal start time" do
    start = (now + 1.day).to_i * 1000 + 999.0
    expect(described_class.upcoming([{ "name" => "A", "startTime" => start }]).first.starts_at)
      .to eq(now + 1.day)
  end

  it "compares with the current time cut to whole seconds", :own_clock do
    travel_to(now + 0.7.seconds, with_usec: true) do
      names = described_class.upcoming([event("past", now - 1.second), event("now", now)]).map(&:name)
      expect(names).to eq(["now"])
    end
  end

  it "sorts soonest first and keeps the first five by default" do
    events = (1..7).map { |i| event("E#{8 - i}", now + (8 - i).days) }.shuffle
    expect(described_class.upcoming(events).map(&:name)).to eq(%w[E1 E2 E3 E4 E5])
  end

  it "takes the limit given" do
    events = (1..4).map { |i| event("E#{i}", now + i.days) }
    expect(described_class.upcoming(events, limit: 2).map(&:name)).to eq(%w[E1 E2])
  end

  it "accepts a decimal start time" do
    result = described_class.upcoming([{ "name" => "A", "startTime" => ((now + 1.day).to_i * 1000).to_f }])
    expect(result.map(&:name)).to eq(["A"])
  end

  it "raises Unreadable when the events are not a list" do
    [nil, {}, "x"].each do |value|
      expect { described_class.upcoming(value) }.to raise_error(FeedItems::Unreadable, "events is not a list")
    end
  end

  {
    "is not an object" => ["x", "not_an_object"],
    "has no startTime" => [{ "name" => "A" }, "start_time_unreadable"],
    "has a string startTime" => [{ "name" => "A", "startTime" => "1" }, "start_time_unreadable"],
    "has an infinite startTime" => [{ "name" => "A", "startTime" => Float::INFINITY }, "start_time_unreadable"],
    "has a NaN startTime" => [{ "name" => "A", "startTime" => Float::NAN }, "start_time_unreadable"]
  }.each do |shape, (bad, reason)|
    it "leaves out an event that #{shape} and reports it" do
      expect(described_class.upcoming([bad, event("ok", now + 1.day)]).map(&:name)).to eq(["ok"])
      expect(Rails.logger).to have_received(:warn).with("Workshop events: 1 items left out (#{reason}: 1)")
    end
  end

  describe "events, lists and start times of other numeric and collection classes" do
    it "reads an event that is a Hash subclass from a list that is an Array subclass" do
      list = Class.new(Array).new([ActiveSupport::HashWithIndifferentAccess.new(event("A", now + 1.day))])
      expect(described_class.upcoming(list).map(&:name)).to eq(["A"])
    end

    it "reads a start time that is a BigDecimal" do
      start = BigDecimal(((now + 1.day).to_i * 1000).to_s)
      expect(described_class.upcoming([{ "name" => "A", "startTime" => start }]).map(&:name)).to eq(["A"])
    end
  end
end
