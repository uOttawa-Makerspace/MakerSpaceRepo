# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApplicationHelper, type: :helper do
  describe "#date_sort_key" do
    {
      "a time in winter" => [Time.new(2026, 1, 15, 10, 30, 0, "-05:00"), "2026-01-15T15:30:00Z"],
      "a time in summer" => [Time.new(2026, 7, 15, 10, 30, 0, "-04:00"), "2026-07-15T14:30:00Z"]
    }.each do |name, (time, key)|
      it "gives #{name} in UTC" do
        expect(helper.date_sort_key(time.in_time_zone("America/Toronto"))).to eq(key)
      end
    end

    it "gives nothing without a date" do
      expect(helper.date_sort_key(nil)).to be_nil
    end
  end
end
