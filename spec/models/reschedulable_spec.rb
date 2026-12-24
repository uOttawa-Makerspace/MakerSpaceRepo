# frozen_string_literal: true

require "rails_helper"

RSpec.describe Reschedulable do
  let(:zone) { Time.zone }
  let(:first) { zone.local(2027, 10, 31, 1, 30) }
  let(:series) do
    build(:staff_unavailability, start_time: first, end_time: first + 1.hour, recurrence_rule: "DTSTART:20271031T053000Z\nRRULE:FREQ=WEEKLY;BYDAY=SU")
  end
  let(:posted) { [Time.utc(2027, 11, 7, 5, 30), Time.utc(2027, 11, 7, 7, 30)] }

  describe "#times_after_update" do
    it "gives the posted times" do
      expect(series.times_after_update(*posted, keep: false)).to eq(posted)
    end

    it "gives its own times when they are kept" do
      expect(series.times_after_update(*posted, keep: true)).to eq([first, first + 1.hour])
    end

    it "gives a series its date at the posted clock time for the posted length" do
      expect(series.times_after_update(*posted, keep: false, series: true)).to eq([first, first + 2.hours])
    end

    it "reads the clock time in Toronto, where 01:02Z on 2027-05-06 is the evening before" do
      result = series.times_after_update(Time.utc(2020, 1, 1, 13, 45, 30), Time.utc(2020, 1, 1, 14, 45, 30), keep: false, series: true)
      expect(result.first).to eq(zone.local(2027, 10, 31, 8, 45, 30))
      expect(result.first.time_zone.name).to eq("America/Toronto")
    end
  end

  describe "#occurrence_after_update" do
    it "excludes the posted date at the series' clock time and takes the posted times" do
      expect(series.occurrence_after_update(Time.utc(2027, 11, 14, 17, 0), Time.utc(2027, 11, 14, 18, 0), keep: false))
        .to eq([zone.local(2027, 11, 14, 1, 30), Time.utc(2027, 11, 14, 17, 0), Time.utc(2027, 11, 14, 18, 0)])
    end

    it "gives the real occurrence nearest the posted start when the times are kept" do
      expect(series.occurrence_after_update(*posted, keep: true)).to eq([Time.utc(2027, 11, 7, 5, 30), Time.utc(2027, 11, 7, 5, 30), Time.utc(2027, 11, 7, 6, 30)])
    end

    it "takes the posted times when the kept occurrence is no longer in the series" do
      gone = build(:staff_unavailability, start_time: first, end_time: first + 1.hour, recurrence_rule: "#{series.recurrence_rule}\nEXDATE:20271107T053000Z")
      expect(gone.occurrence_after_update(*posted, keep: true)).to eq([zone.local(2027, 11, 7, 1, 30), *posted])
    end

    it "replaces the opened occurrence, not one of the posted date" do
      expect(series.occurrence_after_update(*posted, keep: false, opened: Time.utc(2027, 11, 14, 6, 30)))
        .to eq([Time.utc(2027, 11, 14, 6, 30), *posted])
    end

    it "gives the opened occurrence's own times when they are kept" do
      expect(series.occurrence_after_update(*posted, keep: true, opened: Time.utc(2027, 11, 14, 6, 30)))
        .to eq([Time.utc(2027, 11, 14, 6, 30), Time.utc(2027, 11, 14, 6, 30), Time.utc(2027, 11, 14, 7, 30)])
    end

    it "excludes the posted date of an old page even when an occurrence is a day away" do
      expect(series.occurrence_after_update(Time.utc(2027, 11, 15, 5, 0), Time.utc(2027, 11, 15, 6, 0), keep: false))
        .to eq([zone.local(2027, 11, 15, 1, 30), Time.utc(2027, 11, 15, 5, 0), Time.utc(2027, 11, 15, 6, 0)])
    end

    it "compares the opened time as a Toronto wall clock, whatever zone the app is in" do
      second = Time.utc(2027, 11, 7, 6, 30)
      night = build(:staff_unavailability, start_time: second.in_time_zone(zone), end_time: second + 1.hour,
                                           recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=SU")

      answer = Time.use_zone("UTC") do
        night.occurrence_after_update(*posted, keep: true, opened: Time.utc(2027, 11, 7, 5, 30))
      end

      expect(answer&.first).to eq(second)
    end

    it "takes the opened time as it is when the stored rule cannot be expanded, so that the save refuses the rule" do
      hourly = series.tap { |entry| entry.recurrence_rule = "RRULE:FREQ=HOURLY" }
      opened = Time.utc(2027, 11, 8, 6, 30)

      answer = hourly.occurrence_after_update(*posted, keep: true, opened: opened)

      expect(answer).to eq([opened, opened, opened + 1.hour])
    end

    it "is nil when nothing is near the opened time" do
      opened = Time.utc(2027, 11, 10, 6, 30)

      expect(series.occurrence_after_update(*posted, keep: true, opened: opened)).to be_nil
    end

    it "is nil when the opened time is no occurrence of the series" do
      expect(series.occurrence_after_update(*posted, keep: true, opened: Time.utc(2027, 11, 8, 6, 30))).to be_nil
    end
  end
end
