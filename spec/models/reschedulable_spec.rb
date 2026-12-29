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

    it "gives a series its date at the posted clock times" do
      # 1:30 to 2:30 on the night the clocks go back (2 real hours) is one hour on the series' own date
      expect(series.times_after_update(*posted, keep: false, series: true)).to eq([first, first + 1.hour])
    end

    it "gives a series that starts on a change night the posted clock times, not the posted length" do
      series.start_time = zone.local(2027, 3, 14, 0)
      series.end_time = zone.local(2027, 3, 14, 8)
      posted_night = [zone.local(2027, 3, 21, 0), zone.local(2027, 3, 21, 8)]
      entered = [zone.local(2027, 3, 14, 0), zone.local(2027, 3, 14, 8)]
      # Toronto's clock, whatever zone the app is in
      Time.use_zone("Asia/Tokyo") do
        expect(series.times_after_update(*posted_night, keep: false, series: true)).to eq(entered)
      end
    end

    it "gives the posted length when the series' first date skips the posted start" do
      series.start_time = zone.local(2027, 3, 14, 10)
      posted_later = [zone.local(2027, 3, 21, 2, 15), zone.local(2027, 3, 21, 3, 45)]
      expect(series.times_after_update(*posted_later, keep: false, series: true))
        .to eq([zone.local(2027, 3, 14, 3, 15), zone.local(2027, 3, 14, 4, 45)])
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
      # entered as 1:30 to 2:30, which on the night the clocks go back is two hours
      expect(series.occurrence_after_update(*posted, keep: true)).to eq([Time.utc(2027, 11, 7, 5, 30), Time.utc(2027, 11, 7, 5, 30), Time.utc(2027, 11, 7, 7, 30)])
    end

    it "gives an occurrence of a rule that cannot be read the series' clock times" do
      night = build(:staff_unavailability, start_time: zone.local(2027, 3, 7, 0), end_time: zone.local(2027, 3, 7, 8),
                                           recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=SU\nEXDATE:20271399T000000Z")
      opened, ended = [0, 8].map { |hour| zone.local(2027, 3, 14, hour) }
      # Toronto's clock, whatever zone the app is in
      Time.use_zone("Asia/Tokyo") do
        expect(night.occurrence_after_update(*posted, keep: true, opened: opened)).to eq([opened, opened, ended])
      end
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
