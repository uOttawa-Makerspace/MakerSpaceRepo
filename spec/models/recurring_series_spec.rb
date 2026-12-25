# frozen_string_literal: true

require "rails_helper"

RSpec.describe RecurringSeries do
  let(:zone) { ActiveSupport::TimeZone["America/Toronto"] }

  def at(*parts) = zone.local(*parts)

  def series(rule, starts_at, ends_at, **) = described_class.new(rule: rule, starts_at: starts_at, ends_at: ends_at, **)

  def starting(series, from, to, limit: 500) = series.occurrences_starting_in(from..to, limit: limit)

  def times(result) = result.occurrences.map { |o| o.starts_at.iso8601 }

  describe "the spring-forward Sunday (2027-03-14)" do
    let(:shift) { series("RRULE:FREQ=WEEKLY;BYDAY=SU;COUNT=3", at(2027, 3, 7, 1), at(2027, 3, 7, 3)) }

    it "keeps the clock times of a timed series across the change, an hour less that night" do
      found = starting(shift, at(2027, 3, 1), at(2027, 4, 1)).occurrences
      expect(found.map { |o| (o.ends_at - o.starts_at).to_i }).to eq([7200, 3600, 7200])
      expect(found[1].starts_at.iso8601).to eq("2027-03-14T01:00:00-05:00")
      expect(found[1].ends_at.iso8601).to eq("2027-03-14T03:00:00-04:00")
    end

    it "moves a nonexistent 02:30 forward to 03:30" do
      daily = series("RRULE:FREQ=DAILY;COUNT=3", at(2027, 3, 13, 2, 30), at(2027, 3, 13, 3, 30))
      expect(times(starting(daily, at(2027, 3, 1), at(2027, 4, 1))))
        .to eq(%w[2027-03-13T02:30:00-05:00 2027-03-14T03:30:00-04:00 2027-03-15T02:30:00-04:00])
    end

    it "advances an all-day series by calendar days, so it stays all-day on the change day" do
      all_day = series("RRULE:FREQ=DAILY;COUNT=3", at(2027, 3, 13), at(2027, 3, 14))
      found = starting(all_day, at(2027, 3, 1), at(2027, 4, 1)).occurrences
      expect(found.map(&:all_day)).to all(be(true))
      expect(found.map { |o| o.ends_at.iso8601 }).to eq(%w[2027-03-14T00:00:00-05:00 2027-03-15T00:00:00-04:00 2027-03-16T00:00:00-04:00])
    end
  end

  describe ".from_ics" do
    def events(*components)
      body = components.map { |lines| ["BEGIN:VEVENT", "UID:u1", "DTSTAMP:20270101T000000Z", *lines, "END:VEVENT"] }
      Icalendar::Calendar.parse(["BEGIN:VCALENDAR", "VERSION:2.0", *body, "END:VCALENDAR"].join("\r\n")).first.events
    end

    def from_ics(starts_at, *components)
      master, *overrides = events(*components)
      described_class.from_ics(master, overrides, starts_at: starts_at, ends_at: starts_at + 1.hour)
    end

    it "keeps the file's rule and leaves out each exception date and each modified instance, once" do
      series = from_ics(at(2027, 3, 1, 10),
                        ["DTSTART:20270301T150000Z", "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=6",
                         "EXDATE:20270308T150000Z,20270315T140000Z", "EXDATE:20270322T140000Z"],
                        ["RECURRENCE-ID:20270329T140000Z", "DTSTART:20270330T140000Z"],
                        ["RECURRENCE-ID:20270322T140000Z", "DTSTART:20270323T140000Z"])

      stamps = %w[20270308T150000Z 20270315T140000Z 20270322T140000Z 20270329T140000Z]
      left_out = stamps.map { |stamp| "EXDATE:#{stamp}" }
      expect(series.rule).to eq(["RRULE:FREQ=WEEKLY;COUNT=6;BYDAY=MO", *left_out].join("\n"))
      expect(times(starting(series, at(2027, 3, 1), at(2027, 5, 1))))
        .to eq(%w[2027-03-01T10:00:00-05:00 2027-04-05T10:00:00-04:00])
    end

    it "reads a date exception as midnight in the series' zone" do
      paris = ActiveSupport::TimeZone["Europe/Paris"]
      lines = ["DTSTART;VALUE=DATE:20270301", "RRULE:FREQ=DAILY;COUNT=3", "EXDATE;VALUE=DATE:20270302"]
      series = from_ics(paris.local(2027, 3, 1), lines)

      expect(series.rule).to eq("RRULE:FREQ=DAILY;COUNT=3\nEXDATE:20270301T230000Z")
    end

    # A series as the file gives it, from `first` to `last`, and its occurrence that starts on `day`.
    def imported_on(day, first, last)
      file = %w[BEGIN:VCALENDAR VERSION:2.0 BEGIN:VEVENT UID:a RRULE:FREQ=DAILY END:VEVENT END:VCALENDAR]
      master = Icalendar::Calendar.parse(file.join("\r\n")).first.events.first
      imported = described_class.from_ics(master, [], starts_at: first, ends_at: last)
      starting(imported, day, day.end_of_day).occurrences.first
    end

    it "keeps the exact length of a timed series on a night the clocks change (RFC 5545)" do
      found = imported_on(at(2027, 3, 14), at(2027, 3, 1, 0), at(2027, 3, 1, 8))
      expect(found.ends_at.iso8601).to eq("2027-03-14T09:00:00-04:00")
    end

    it "keeps an all-day series to its day on the 23-hour day" do
      found = imported_on(at(2027, 3, 14), at(2027, 3, 1), at(2027, 3, 2))
      expect([found.all_day, found.ends_at.iso8601]).to eq([true, "2027-03-15T00:00:00-04:00"])
    end

    it "is the rule alone when nothing is left out" do
      series = from_ics(at(2027, 3, 1, 10), ["DTSTART:20270301T150000Z", "RRULE:FREQ=DAILY;COUNT=2"])

      expect(series.rule).to eq("RRULE:FREQ=DAILY;COUNT=2")
    end
  end

  describe "#occurrences_in (a calendar window)" do
    def window(from, to) = CalendarWindow.new(from, to)

    it "keeps an occurrence that started before the window and reaches into it" do
      nightly = series("RRULE:FREQ=DAILY", at(2027, 3, 1, 22), at(2027, 3, 2, 2))
      found = nightly.occurrences_in(window(at(2027, 3, 5, 1), at(2027, 3, 5, 23)))
      expect(found.map { |o| o.starts_at.iso8601 }).to eq(%w[2027-03-04T22:00:00-05:00 2027-03-05T22:00:00-05:00])
    end

    it "moves the skipped 02:30 forward and leaves out an exclusion at the instant the dialog posts" do
      weekly = series("RRULE:FREQ=WEEKLY;BYDAY=SU\nEXDATE:20270321T063000Z", at(2027, 3, 7, 2, 30), at(2027, 3, 7, 3, 30))
      found = weekly.occurrences_in(window(at(2027, 3, 8), at(2027, 3, 29)))
      expect(found.map { |o| o.starts_at.iso8601 }).to eq(%w[2027-03-14T03:30:00-04:00 2027-03-28T02:30:00-04:00])
    end

    it "keeps an all-day occurrence of the day before the window, which reaches into it" do
      all_day = series("RRULE:FREQ=DAILY", at(2027, 3, 1), at(2027, 3, 2))
      found = all_day.occurrences_in(window(at(2027, 3, 14, 12), at(2027, 3, 14, 13)))
      expect(found.map { |o| o.starts_at.iso8601 }).to eq(%w[2027-03-14T00:00:00-05:00])
    end

    it "keeps an all-day occurrence that the window reaches only in the 25th hour of the day the clocks go back" do
      all_day = series("RRULE:FREQ=DAILY;COUNT=10", at(2027, 11, 1), at(2027, 11, 2))
      found = all_day.occurrences_in(window(at(2027, 11, 7, 23, 30), at(2027, 11, 7, 23, 45)))
      expect(found.map { |o| o.starts_at.iso8601 }).to eq(%w[2027-11-07T00:00:00-04:00])
    end

    it "keeps an occurrence that the window reaches only in the hour the autumn night adds" do
      daily = series("RRULE:FREQ=DAILY", at(2027, 11, 1, 0), at(2027, 11, 1, 8))
      found = daily.occurrences_in(CalendarWindow.new(at(2027, 11, 7, 7, 30), at(2027, 11, 7, 12)))
      expect(found.map { |o| o.starts_at.iso8601 }).to eq(%w[2027-11-07T00:00:00-04:00])
    end

    # First entered on the March change night, where the real length is an hour under the clock's, and asked for in
    # November, where it is an hour over: two hours longer than the series.
    { "a day" => [15, "2027-11-08"], "two days" => [16, "2027-11-09"] }.each do |length, (last_day, from)|
      it "keeps an occurrence of #{length} that is two hours longer than the series and reaches into the window" do
        weekly = series("RRULE:FREQ=WEEKLY;BYDAY=SU", at(2027, 3, 14), at(2027, 3, last_day, 0, 30))
        found = weekly.occurrences_in(window(zone.parse(from), zone.parse(from) + 12.hours))
        expect(found.map { |o| o.starts_at.iso8601 }).to eq(%w[2027-11-07T00:00:00-04:00])
      end
    end

    it "keeps an occurrence longer than a day that started well before the window" do
      long = series("RRULE:FREQ=WEEKLY", at(2027, 5, 3, 9), at(2027, 5, 5, 9))
      found = long.occurrences_in(window(at(2027, 5, 4, 15), at(2027, 5, 4, 16)))
      expect(found.map { |o| o.starts_at.iso8601 }).to eq(%w[2027-05-03T09:00:00-04:00])
    end

    it "gives each occurrence the entry it was asked with" do
      entry = Object.new
      daily = series("RRULE:FREQ=DAILY;COUNT=2", at(2027, 5, 3, 9), at(2027, 5, 3, 10))
      found = daily.occurrences_in(window(at(2027, 5, 1), at(2027, 5, 8)), entry: entry)
      expect(found.map(&:entry)).to eq([entry, entry])
    end

    it "is the one occurrence of a series with no rule, when it overlaps the window" do
      once = series(nil, at(2027, 3, 14, 9), at(2027, 3, 14, 10))
      expect(once.occurrences_in(window(at(2027, 3, 14), at(2027, 3, 15))).map(&:starts_at)).to eq([at(2027, 3, 14, 9)])
      expect(once.occurrences_in(window(at(2027, 3, 15), at(2027, 3, 16)))).to eq([])
    end
  end

  describe "Occurrence#overlaps?" do
    def occurrence(from, to) = described_class::Occurrence.new(starts_at: from, ends_at: to, all_day: false, entry: nil)

    it "is true for occurrences that share some time, and not for ones that only touch" do
      event = occurrence(at(2027, 3, 17, 10), at(2027, 3, 17, 11))
      expect(occurrence(at(2027, 3, 17, 10, 30), at(2027, 3, 17, 12)).overlaps?(event)).to be(true)
      expect(occurrence(at(2027, 3, 17, 11), at(2027, 3, 17, 12)).overlaps?(event)).to be(false)
    end

    it "is false for an occurrence of no length (a moment), even inside the other" do
      moment = occurrence(at(2027, 3, 17, 10, 30), at(2027, 3, 17, 10, 30))
      expect(moment.overlaps?(occurrence(at(2027, 3, 17, 10), at(2027, 3, 17, 11)))).to be(false)
    end
  end

  describe "Occurrence#feed_row" do
    it "sends the times with their Toronto offset, an id with the start for a series, and the start as an instant" do
      occurrence = described_class::Occurrence.new(starts_at: at(2027, 11, 7, 1, 30) + 1.hour, ends_at: at(2027, 11, 7, 3), all_day: false, entry: nil)
      expect(occurrence.feed_row(7, { title: "Class", extendedProps: { a: 1 } }, id_per_start: true)).to eq(
        title: "Class", id: "7@#{Time.utc(2027, 11, 7, 6, 30).to_i}", start: "2027-11-07T01:30:00-05:00", end: "2027-11-07T03:00:00-05:00",
        allDay: false, extendedProps: { a: 1, occurrenceStart: "2027-11-07T06:30:00Z" }
      )
    end

    it "sends an all-day occurrence as Toronto dates and a single entry under its own key" do
      occurrence = described_class::Occurrence.new(starts_at: at(2027, 3, 14), ends_at: at(2027, 3, 15), all_day: true, entry: nil)
      expect(occurrence.feed_row("uid", { extendedProps: {} }, id_per_start: false))
        .to include(id: "uid", start: "2027-03-14", end: "2027-03-15", allDay: true)
    end

  end

  describe "the fall-back Sunday (2027-11-07)" do
    it "lists a repeated 01:30 once, at its first instant, and keeps COUNT" do
      daily = series("RRULE:FREQ=DAILY;COUNT=3", at(2027, 11, 6, 1, 30), at(2027, 11, 6, 2, 30))
      expect(times(starting(daily, at(2027, 11, 1), at(2027, 12, 1))))
        .to eq(%w[2027-11-06T01:30:00-04:00 2027-11-07T01:30:00-04:00 2027-11-08T01:30:00-05:00])
    end

    it "keeps the clock times of a timed series across the change, an hour more that night" do
      weekly = series("RRULE:FREQ=WEEKLY;BYDAY=SU;COUNT=2", at(2027, 10, 31, 0, 30), at(2027, 10, 31, 2, 30))
      second = starting(weekly, at(2027, 10, 1), at(2027, 12, 1)).occurrences.last
      expect(second.ends_at.iso8601).to eq("2027-11-07T02:30:00-05:00")
    end

    it "advances an all-day series by calendar days (25 hours on the change day)" do
      all_day = series("RRULE:FREQ=DAILY;COUNT=3", at(2027, 11, 6), at(2027, 11, 7))
      found = starting(all_day, at(2027, 11, 1), at(2027, 12, 1)).occurrences
      expect(found.map { |o| o.ends_at.iso8601 }).to eq(%w[2027-11-07T00:00:00-04:00 2027-11-08T00:00:00-05:00 2027-11-09T00:00:00-05:00])
    end
  end

  describe "COUNT and exclusions" do
    it "counts an excluded occurrence against COUNT" do
      rule = "DTSTART:20270501T100000Z\nRRULE:FREQ=DAILY;COUNT=3\nEXDATE:20270502T100000Z"
      daily = series(rule, at(2027, 5, 1, 6), at(2027, 5, 1, 7))
      expect(times(starting(daily, at(2027, 4, 1), at(2027, 6, 1)))).to eq(%w[2027-05-01T06:00:00-04:00 2027-05-03T06:00:00-04:00])
    end

    it "takes exclusions as instants: UTC, Toronto wall time, and several in one line" do
      rule = "RRULE:FREQ=DAILY;COUNT=5\nEXDATE:20270501T100000Z,20270502T060000\nEXDATE;TZID=America/Toronto:20270503T060000"
      daily = series(rule, at(2027, 5, 1, 6), at(2027, 5, 1, 7))
      expect(times(starting(daily, at(2027, 4, 1), at(2027, 6, 1)))).to eq(%w[2027-05-04T06:00:00-04:00 2027-05-05T06:00:00-04:00])
    end

    it "applies COUNT from the series start when the window opens later" do
      daily = series("RRULE:FREQ=DAILY;COUNT=4", at(2027, 5, 1, 6), at(2027, 5, 1, 7))
      expect(times(starting(daily, at(2027, 5, 3), at(2027, 6, 1)))).to eq(%w[2027-05-03T06:00:00-04:00 2027-05-04T06:00:00-04:00])
    end
  end

  describe "limits" do
    let(:daily) { series("RRULE:FREQ=DAILY", at(2027, 5, 1, 6), at(2027, 5, 1, 7)) }

    it "stops at the limit and says it was cut short" do
      result = starting(daily, at(2027, 5, 1), at(2027, 8, 1), limit: 3)
      expect([result.occurrences.size, result.truncated]).to eq([3, true])
    end

    it "is not truncated when the occurrences fit exactly" do
      result = starting(daily, at(2027, 5, 1), at(2027, 5, 3, 12), limit: 3)
      expect([result.occurrences.size, result.truncated]).to eq([3, false])
    end
  end

  describe "rule parts the library handles" do
    def monthly(rule, start) = series("RRULE:#{rule}", start, start + 1.hour)

    it "honours BYSETPOS=-1 over a set of weekdays (the last weekday of the month)" do
      last = monthly("FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1", at(2027, 2, 26, 9))
      expect(times(starting(last, at(2027, 2, 1), at(2027, 6, 1))).map { |t| t[0, 10] }).to eq(%w[2027-02-26 2027-03-31 2027-04-30 2027-05-31])
    end

    it "honours BYSETPOS=2 with one weekday (the second Sunday), on both sides of the clock change" do
      second = monthly("FREQ=MONTHLY;BYDAY=SU;BYSETPOS=2", at(2027, 2, 14, 2, 30))
      expect(times(starting(second, at(2027, 2, 1), at(2027, 5, 1))))
        .to eq(%w[2027-02-14T02:30:00-05:00 2027-03-14T03:30:00-04:00 2027-04-11T02:30:00-04:00])
    end

    it "honours BYSETPOS=1 (the first Sunday, in the repeated hour on 2027-11-07)" do
      first = monthly("FREQ=MONTHLY;BYDAY=SU;BYSETPOS=1", at(2027, 10, 3, 1, 30))
      expect(times(starting(first, at(2027, 10, 1), at(2027, 12, 31))))
        .to eq(%w[2027-10-03T01:30:00-04:00 2027-11-07T01:30:00-04:00 2027-12-05T01:30:00-05:00])
    end

    it "honours several BYSETPOS positions at once" do
      both = monthly("FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=1,-1", at(2027, 3, 1, 9))
      expect(times(starting(both, at(2027, 3, 1), at(2027, 5, 1))).map { |t| t[0, 10] }).to eq(%w[2027-03-01 2027-03-31 2027-04-01 2027-04-30])
    end

    it "honours BYWEEKNO" do
      yearly = series("RRULE:FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO;COUNT=2", at(2027, 5, 17, 9), at(2027, 5, 17, 10))
      expect(times(starting(yearly, at(2027, 1, 1), at(2029, 1, 1))).map { |t| t[0, 10] }).to eq(%w[2027-05-17 2028-05-15])
    end

    it "includes the last day of a date UNTIL and of an all-day series" do
      timed = series("RRULE:FREQ=DAILY;UNTIL=20270303", at(2027, 3, 1, 22), at(2027, 3, 1, 23))
      expect(times(starting(timed, at(2027, 3, 1), at(2027, 4, 1))).size).to eq(3)
      all_day = series("RRULE:FREQ=DAILY;UNTIL=20270315", at(2027, 3, 13), at(2027, 3, 14))
      expect(times(starting(all_day, at(2027, 3, 1), at(2027, 4, 1)))).to eq(%w[2027-03-13T00:00:00-05:00 2027-03-14T00:00:00-05:00 2027-03-15T00:00:00-04:00])
    end

    it "reads an UNTIL without Z as Toronto wall time and one with Z as that instant" do
      bare = series("RRULE:FREQ=DAILY;UNTIL=20270302T090000", at(2027, 3, 1, 9), at(2027, 3, 1, 10))
      zulu = series("RRULE:FREQ=DAILY;UNTIL=20270302T140000Z", at(2027, 3, 1, 9), at(2027, 3, 1, 10))
      expect(times(starting(bare, at(2027, 3, 1), at(2027, 4, 1))).size).to eq(2)
      expect(times(starting(zulu, at(2027, 3, 1), at(2027, 4, 1))).size).to eq(2)
    end

    it "leaves a UNTIL with Z alone, whatever the time" do
      zulu = series("RRULE:FREQ=DAILY;UNTIL=20270304T110000Z", at(2027, 3, 1, 6), at(2027, 3, 1, 7))
      expect(times(starting(zulu, at(2027, 3, 1), at(2027, 4, 1))).size).to eq(4)
    end

    it "takes a VALUE=DATE exclusion as that day's midnight" do
      all_day = series("RRULE:FREQ=DAILY;COUNT=3\nEXDATE;VALUE=DATE:20270314", at(2027, 3, 13), at(2027, 3, 14))
      expect(times(starting(all_day, at(2027, 3, 1), at(2027, 4, 1)))).to eq(%w[2027-03-13T00:00:00-05:00 2027-03-15T00:00:00-04:00])
    end

    it "refuses a rule finer than daily when the series is built" do
      expect { series("RRULE:FREQ=HOURLY;COUNT=3", at(2027, 11, 7, 0), at(2027, 11, 7, 0, 30)) }
        .to raise_error(described_class::UnsupportedRule, /HOURLY/)
    end

    it "names the finer-than-daily frequency as the rule wrote it, and nothing else" do
      expect { series("RRULE:freq=hourly;COUNT=3", at(2027, 11, 7, 0), at(2027, 11, 7, 0, 30)) }
        .to raise_error(described_class::UnsupportedRule, "repeat rules finer than daily are not supported: hourly")
      expect { series("RRULE:FREQ=MINUTELY", at(2027, 11, 7, 0), at(2027, 11, 7, 0, 30)) }
        .to raise_error(described_class::UnsupportedRule, "repeat rules finer than daily are not supported: MINUTELY")
    end

    {
      "an UNTIL that is not a date" => ["RRULE:FREQ=DAILY;UNTIL=garbage", 'no time information in "garbage"'],
      "an empty UNTIL" => ["RRULE:FREQ=DAILY;UNTIL=", 'no time information in ""'],
      "an UNTIL with a month 13" => ["RRULE:FREQ=DAILY;UNTIL=20271345T000000Z", "argument out of range"],
      "a local UNTIL with a month 13" => ["RRULE:FREQ=DAILY;UNTIL=20271345T000000", "argument out of range"],
      "a date UNTIL with a month 13" => ["RRULE:FREQ=DAILY;UNTIL=20271345", "argument out of range"],
      "a local UNTIL with a time but no seconds" =>
        ["RRULE:FREQ=DAILY;UNTIL=20271231T1200", "UNTIL=20271231T1200 is not a date or a date and time"],
      "a local UNTIL with only an hour" =>
        ["RRULE:FREQ=DAILY;UNTIL=20271231T12", "UNTIL=20271231T12 is not a date or a date and time"],
      "a UNTIL with Z and a time but no seconds" =>
        ["RRULE:FREQ=DAILY;UNTIL=20271231T1200Z", "UNTIL=20271231T1200Z is not a date or a date and time"],
      "a date UNTIL with Z" =>
        ["RRULE:FREQ=DAILY;UNTIL=20271231Z", "UNTIL=20271231Z is not a date or a date and time"],
      "an EXDATE with a month 13" => ["RRULE:FREQ=DAILY\nEXDATE:20271345T000000Z", "argument out of range"]
    }.each do |name, (rule, why)|
      it "says why #{name} cannot be read" do
        expect { starting(series(rule, at(2027, 3, 1), at(2027, 3, 2)), at(2027, 3, 1), at(2027, 4, 1)) }
          .to raise_error(described_class::UnsupportedRule, "the repeat rule has a date that cannot be read: #{why}")
      end
    end

    it "hands the repeat library an UNTIL in UTC: the end of a date, a wall time, or the instant as given" do
      body = ->(rule) { series(rule, at(2027, 3, 1), at(2027, 3, 2)).send(:rule_body) }
      expect(body.call("RRULE:FREQ=DAILY;UNTIL=20270303")).to eq("FREQ=DAILY;UNTIL=20270304T045959Z")
      expect(body.call("RRULE:FREQ=DAILY;UNTIL=20270303T090000")).to eq("FREQ=DAILY;UNTIL=20270303T140000Z")
      expect(body.call("RRULE:FREQ=DAILY;UNTIL=20270303T090000Z;COUNT=2"))
        .to eq("FREQ=DAILY;UNTIL=20270303T090000Z;COUNT=2")
    end

    {
      "an UNTIL that is not a date" => "RRULE:FREQ=DAILY;UNTIL=garbage",
      "an empty UNTIL" => "RRULE:FREQ=DAILY;UNTIL=",
      "an UNTIL with a month 13" => "RRULE:FREQ=DAILY;UNTIL=20271345T000000Z",
      "a local UNTIL with a month 13" => "RRULE:FREQ=DAILY;UNTIL=20271345T000000",
      "a date UNTIL with a month 13" => "RRULE:FREQ=DAILY;UNTIL=20271345",
      "a local UNTIL with a time but no seconds" => "RRULE:FREQ=DAILY;UNTIL=20271231T1200",
      "a UNTIL with Z and a time but no seconds" => "RRULE:FREQ=DAILY;UNTIL=20271231T1200Z",
      "an EXDATE with a month 13" => "RRULE:FREQ=DAILY\nEXDATE:20271345T000000Z"
    }.each do |name, rule|
      it "refuses #{name} as an unsupported rule, not an argument error" do
        expect { starting(series(rule, at(2027, 3, 1), at(2027, 3, 2)), at(2027, 3, 1), at(2027, 4, 1)) }
          .to raise_error(described_class::UnsupportedRule)
      end
    end

    it "names the rule errors a caller may fall back on, and not a bare ArgumentError" do
      expect(described_class::UNREADABLE_RULE).to contain_exactly(RRule::InvalidRRule, described_class::UnsupportedRule)
    end

    it "raises for a rule the library cannot read" do
      expect { starting(series("RRULE:FREQ=DAILY;COUNT=abc", at(2027, 3, 1), at(2027, 3, 2)), at(2027, 3, 1), at(2027, 4, 1)) }
        .to raise_error(RRule::InvalidRRule)
    end
  end

  describe "#check_readable" do
    def check(rule) = series(rule, at(2027, 3, 1), at(2027, 3, 2)).check_readable

    # The library fails on each of these with something else than its InvalidRRule, some only once it walks.
    %w[COUNT COUNT= UNTIL BYDAY BYDAY= BYDAY=x BYDAY=mo BYDAY=,MO BYDAY=MO,1 BYMONTH= BYMONTHDAY BYYEARDAY=
       BYWEEKNO BYSETPOS= BYHOUR BYHOUR=24 BYHOUR=-1 BYHOUR=9,99 BYMINUTE=60 BYSECOND=60].each do |part|
      it "names a rule with #{part} unreadable" do
        expect { check("RRULE:FREQ=WEEKLY;#{part}") }
          .to raise_error(described_class::UnsupportedRule, "the repeat rule has a part that cannot be read: #{part}")
      end
    end

    it "reads every part, not only the first it knows" do
      expect { check("RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=") }.to raise_error(described_class::UnsupportedRule, /COUNT=/)
    end

    it "reads the values at the ends of each clock range, a trailing comma and a part the library ignores" do
      ["BYHOUR=0,23;BYMINUTE=0,59;BYSECOND=0,59", "BYDAY=MO,TU,", "BYDAY=MO, TU", "WKST=SU",
       "X-NOTE"].each do |parts|
        expect(check("RRULE:FREQ=WEEKLY;#{parts}")).to be_nil, parts
      end
    end

    # Walked, not only checked: the library fails on each of these with something else than its InvalidRRule. A month
    # holds no more than the sixth of a weekday, a year the fifty-third; the walk runs from November into January,
    # since a small ordinal too many fails only in December.
    def walk(rule)
      window = CalendarWindow.new(at(2027, 11, 1), at(2028, 2, 1))
      series("RRULE:#{rule}", at(2027, 3, 1, 10), at(2027, 3, 1, 11)).occurrences_in(window)
    end

    ["FREQ=WEEKLY;BYDAY=MO;WKST=XX", "FREQ=WEEKLY;BYDAY=MO;WKST", "FREQ=WEEKLY;BYDAY=MO;WKST=",
     "FREQ=MONTHLY;BYDAY=1XX", "FREQ=YEARLY;BYDAY=1MOX,1XX", "FREQ=MONTHLY;BYDAY=7MO", "FREQ=MONTHLY;BYDAY=-99MO",
     "FREQ=YEARLY;BYMONTH=12;BYDAY=8MO", "BYMONTH=12;FREQ=YEARLY;BYDAY=8MO", "FREQ=YEARLY;BYDAY=55MO",
     "FREQ=YEARLY;BYMONTH=13;BYDAY=1MO", "FREQ=YEARLY;BYMONTH=1,0;BYDAY=1MO"].each do |rule|
      it "names #{rule} unreadable when it is walked" do
        expect { walk(rule) }.to raise_error(described_class::UnsupportedRule, /a part that cannot be read/)
      end
    end

    it "walks the weekdays, ordinals and months at the ends of what it reads" do
      ["FREQ=MONTHLY;BYDAY=2MO", "FREQ=MONTHLY;BYDAY=-1FR", "FREQ=MONTHLY;BYDAY=+6MO,-6SU", "FREQ=YEARLY;BYDAY=53MO",
       "FREQ=YEARLY;BYDAY=-53MO", "FREQ=YEARLY;BYMONTH=1,12;BYDAY=1SA",
       "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR,SA,SU;WKST=MO",
       "FREQ=YEARLY;BYMONTHDAY=1;BYDAY=53MO"].each do |rule|
        expect { walk(rule) }.not_to raise_error, rule
      end
    end

    it "raises what an expansion raises, for the end and for a rule the library cannot read" do
      expect { check("RRULE:FREQ=DAILY;UNTIL=garbage") }.to raise_error(described_class::UnsupportedRule)
      expect { check("RRULE:FREQ=DAILY;COUNT=abc") }.to raise_error(RRule::InvalidRRule)
    end

    it "is nil for a rule that can be read, without walking it" do
      expect_any_instance_of(RRule::Frequency).not_to receive(:advance)
      expect(check("RRULE:FREQ=DAILY")).to be_nil
    end
  end

  describe "a series that starts at the second 01:30 of the fall-back night" do
    let(:second) { at(2027, 11, 7, 1, 30) + 1.hour }

    it "keeps its own start as the first occurrence, then repeats 01:30 standard time" do
      expect(second.iso8601).to eq("2027-11-07T01:30:00-05:00")
      daily = series("RRULE:FREQ=DAILY;COUNT=2", second, second + 1.hour)
      expect(times(starting(daily, at(2027, 11, 1), at(2027, 12, 1)))).to eq(%w[2027-11-07T01:30:00-05:00 2027-11-08T01:30:00-05:00])
    end

    it "keeps the start when the window opens after it" do
      daily = series("RRULE:FREQ=DAILY;COUNT=3", second, second + 1.hour)
      expect(times(starting(daily, at(2027, 11, 8), at(2027, 12, 1)))).to eq(%w[2027-11-08T01:30:00-05:00 2027-11-09T01:30:00-05:00])
    end
  end

  describe "the ends of a window and of a series" do
    it "lists an occurrence that starts exactly at the window's end" do
      daily = series("RRULE:FREQ=DAILY", at(2027, 5, 1, 6), at(2027, 5, 1, 7))
      expect(times(starting(daily, at(2027, 5, 2, 6), at(2027, 5, 3, 6))))
        .to eq(%w[2027-05-02T06:00:00-04:00 2027-05-03T06:00:00-04:00])
    end

    it "lists a second-01:30 start when the window opens exactly at it" do
      second = at(2027, 11, 7, 1, 30) + 1.hour
      daily = series("RRULE:FREQ=DAILY;COUNT=2", second, second + 1.hour)
      expect(times(starting(daily, second, at(2027, 11, 7, 12)))).to eq(%w[2027-11-07T01:30:00-05:00])
    end

    it "is all-day whatever zone the end is given in" do
      all_day = series("RRULE:FREQ=DAILY;COUNT=2", at(2027, 3, 13), at(2027, 3, 14).utc)
      expect(starting(all_day, at(2027, 3, 1), at(2027, 4, 1)).occurrences.map(&:all_day)).to eq([true, true])
    end

    it "repeats a start given in the app's own zone" do
      start = Time.zone.local(2027, 3, 8, 9)
      weekly = series("RRULE:FREQ=WEEKLY;COUNT=2", start, start + 1.hour)
      expect(times(starting(weekly, at(2027, 3, 1), at(2027, 4, 1))))
        .to eq(%w[2027-03-08T09:00:00-05:00 2027-03-15T09:00:00-04:00])
    end
  end

  describe "a series in another zone" do
    it "repeats the wall time of its own zone" do
      paris = ActiveSupport::TimeZone["Europe/Paris"]
      weekly = series("RRULE:FREQ=WEEKLY;BYDAY=SU;COUNT=3", paris.local(2027, 3, 21, 9), paris.local(2027, 3, 21, 10))
      expect(times(starting(weekly, at(2027, 3, 1), at(2027, 5, 1))).map { |t| t[0, 19] }).to eq(%w[2027-03-21T09:00:00 2027-03-28T09:00:00 2027-04-04T09:00:00])
    end
  end

  describe "a window far from the series start" do
    # Repeat-library steps (one per period) taken while the block runs: a bound on the work, not on the time.
    def steps
      count = 0
      allow_any_instance_of(RRule::Frequency).to receive(:advance).and_wrap_original do |original, *args|
        count += 1
        original.call(*args)
      end
      yield
      count
    end

    # What walking from the original start gives: the gem asked directly, as the series did before it moved its start.
    def walked(rule, start, from, to)
      RRule::Rule.new(rule, dtstart: start, tzid: zone.tzinfo.name).between(from, to).map(&:to_i)
    end

    {
      "every third day at the skipped 02:30" => ["FREQ=DAILY;INTERVAL=3", [2026, 10, 26, 2, 30]],
      "every second week on Monday and Wednesday, started on a Wednesday" => ["FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE", [2026, 10, 28, 9]],
      "every second month on the 31st (a short month cannot hold the start)" => ["FREQ=MONTHLY;INTERVAL=2", [2026, 1, 31, 10]],
      "every third month on the last day" => ["FREQ=MONTHLY;INTERVAL=3;BYMONTHDAY=-1", [2026, 3, 14, 10]],
      "every second month on the last weekday" => ["FREQ=MONTHLY;INTERVAL=2;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1", [2026, 10, 30, 9]],
      "every second year on 29 February" => ["FREQ=YEARLY;INTERVAL=2", [2028, 2, 29, 12]],
      "yearly on the second Sunday of March at 02:30" => ["FREQ=YEARLY;BYMONTH=3;BYDAY=SU;BYSETPOS=2", [2026, 3, 8, 2, 30]],
      "every second day at 01:30, in the repeated hour on 2028-11-05" => ["FREQ=DAILY;INTERVAL=2;UNTIL=20290101T050000Z", [2026, 11, 1, 1, 30]],
      "weekly with no interval" => ["FREQ=WEEKLY;BYDAY=SU", [2026, 11, 1, 1, 30]],
      "monthly on the first, started on the 25th" => ["FREQ=MONTHLY;BYMONTHDAY=1", [2026, 10, 25, 10]]
    }.each do |name, (rule, start_parts)|
      it "gives the occurrences of a walk from the original start: #{name}" do
        start = at(*start_parts)
        series = series("RRULE:#{rule}", start, start + 1.hour)
        [[at(2028, 10, 25), at(2028, 11, 15)], [at(2029, 3, 1), at(2029, 4, 15)], [at(2031, 1, 1), at(2031, 2, 1)]].each do |from, to|
          expect(starting(series, from, to).occurrences.map { |o| o.starts_at.to_i }).to eq(walked(rule, start, from, to)), "#{from.to_date}"
        end
      end
    end

    it "keeps the phase of an interval of two digits over a window of several intervals" do
      start = at(2026, 11, 2, 9)
      from = at(2029, 1, 1)
      to = at(2029, 12, 31)
      found = starting(series("RRULE:FREQ=WEEKLY;INTERVAL=12;BYDAY=MO", start, start + 1.hour), from, to)

      expect(found.occurrences.map { |o| o.starts_at.to_i })
        .to eq(walked("FREQ=WEEKLY;INTERVAL=12;BYDAY=MO", start, from, to))
      expect(found.occurrences.size).to be >= 4
    end

    it "costs a few steps for a window in the year 9000, with an interval and without" do
      start = at(2026, 11, 2, 9)
      [["FREQ=WEEKLY;INTERVAL=2;BYDAY=MO", 3], ["FREQ=DAILY;INTERVAL=3", 7], ["FREQ=MONTHLY;INTERVAL=2;BYMONTHDAY=5", 2],
       ["FREQ=YEARLY;INTERVAL=2;BYMONTH=1;BYMONTHDAY=3", 1], ["FREQ=WEEKLY;BYDAY=MO", 4]].each do |rule, expected|
        result = nil
        taken = steps { result = starting(series("RRULE:#{rule}", start, start + 1.hour), at(9000, 1, 1), at(9000, 1, 20)) }
        expect(result.occurrences.size).to be >= 1, rule
        expect(result.occurrences.size).to be <= expected + 1, rule
        expect(taken).to be <= 12, rule
      end
    end

    it "walks a COUNT series from its start and stops at its end, however far the window is" do
      start = at(2026, 11, 2, 9)
      daily = series("RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=10", start, start + 1.hour)
      result = nil
      taken = steps { result = starting(daily, at(9000, 1, 1), at(9000, 1, 20)) }
      expect([result.occurrences, result.truncated]).to eq([[], false])
      expect(taken).to be <= 12
    end

    it "stops a rule that never matches within a hundred years of where it starts walking" do
      start = at(2026, 11, 2, 9)
      bound = (RecurringSeries::MAX_YEARS * 12) + 12
      ["FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30;COUNT=3", "FREQ=MONTHLY;BYMONTH=2;BYMONTHDAY=30;COUNT=3",
       "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30", "FREQ=MONTHLY;BYMONTH=2;BYMONTHDAY=30"].each do |rule|
        [[at(2026, 12, 1), at(2027, 1, 1)], [at(9000, 1, 1), at(9000, 1, 20)]].each do |from, to|
          result = nil
          taken = steps { result = starting(series("RRULE:#{rule}", start, start + 1.hour), from, to) }
          expect(result.occurrences).to be_empty, rule
          expect(taken).to be <= bound, rule
        end
      end
    end

    it "reads a lower-case until like the gem's upper-case one" do
      lower = series("RRULE:FREQ=DAILY;until=20270303", at(2027, 3, 1, 22), at(2027, 3, 1, 23))
      expect(times(starting(lower, at(2027, 3, 1), at(2027, 4, 1))).size).to eq(3)
    end
  end

  describe ".for_record" do
    it "reads an event's rule, start and end" do
      event = build(:event, start_time: at(2027, 3, 13, 9), end_time: at(2027, 3, 13, 10), recurrence_rule: "FREQ=DAILY;COUNT=2")
      expect(times(starting(described_class.for_record(event), at(2027, 3, 1), at(2027, 4, 1))))
        .to eq(%w[2027-03-13T09:00:00-05:00 2027-03-14T09:00:00-04:00])
    end

    it "repeats the Toronto time of day whatever zone the record was read in" do
      Time.use_zone("Europe/Paris") do
        event = build(:event, start_time: at(2027, 3, 8, 9), end_time: at(2027, 3, 8, 10),
                              recurrence_rule: "FREQ=WEEKLY;COUNT=2")
        found = starting(described_class.for_record(event), at(2027, 3, 1), at(2027, 4, 1)).occurrences
        times_of_day = found.map { |o| o.starts_at.in_time_zone(zone).strftime("%m-%d %H:%M") }
        expect(times_of_day).to eq(["03-08 09:00", "03-15 09:00"])
      end
    end

    it "reads a staff unavailability the same way" do
      unavailability = build(:staff_unavailability, start_time: at(2027, 3, 13, 9), end_time: at(2027, 3, 13, 10), recurrence_rule: "FREQ=DAILY;COUNT=2")
      expect(starting(described_class.for_record(unavailability), at(2027, 3, 1), at(2027, 4, 1)).occurrences.size).to eq(2)
    end
  end

  describe "#ended_before?" do
    def daily(body) = series("RRULE:#{body}", at(2027, 3, 1, 10), at(2027, 3, 1, 11))

    it "is true from the moment after the last occurrence an UNTIL or a COUNT leaves" do
      ["FREQ=DAILY;COUNT=3", "FREQ=DAILY;UNTIL=20270303", "FREQ=DAILY;UNTIL=20270303T100000"].each do |body|
        expect(daily(body).ended_before?(at(2027, 3, 3, 10))).to be(false), body
        expect(daily(body).ended_before?(at(2027, 3, 3, 10) + 1.second)).to be(true), body
      end
    end

    it "is false for a series with no end, however far on" do
      expect(daily("FREQ=DAILY").ended_before?(at(2090, 3, 3, 10))).to be(false)
      expect(daily("FREQ=YEARLY;INTERVAL=60").ended_before?(at(2027, 3, 2))).to be(false)
    end

    it "counts an excluded occurrence, since the rule still reaches it" do
      expect(daily("FREQ=DAILY;COUNT=3\nEXDATE:20270303T150000Z").ended_before?(at(2027, 3, 3, 10))).to be(false)
    end
  end

  describe "#first_occurrence" do
    it "is the first start the rule makes from the series start, at the series' Toronto time of day and length" do
      first = series("RRULE:FREQ=WEEKLY;BYDAY=MO", at(2027, 3, 12, 10), at(2027, 3, 12, 11)).first_occurrence
      expect([first.starts_at.iso8601, first.ends_at.iso8601])
        .to eq(%w[2027-03-15T10:00:00-04:00 2027-03-15T11:00:00-04:00])
    end

    it "is the series start when the rule makes it, even when it is excluded" do
      rule = "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=3\nEXDATE:20270308T150000Z"
      excluded = series(rule, at(2027, 3, 8, 10), at(2027, 3, 8, 11))
      expect(excluded.first_occurrence.starts_at.iso8601).to eq("2027-03-08T10:00:00-05:00")
    end

    it "starts the Google copy with the series' real length, which iCalendar gives every occurrence" do
      first = series("RRULE:FREQ=WEEKLY;BYDAY=SU", at(2027, 3, 8, 0), at(2027, 3, 8, 8)).first_occurrence
      expect([first.starts_at.iso8601, first.ends_at.iso8601])
        .to eq(%w[2027-03-14T00:00:00-05:00 2027-03-14T09:00:00-04:00])
    end

    it "is nil when the rule ends before it makes an occurrence" do
      ended = series("RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270309T000000Z", at(2027, 3, 10, 10), at(2027, 3, 10, 11))
      expect(ended.first_occurrence).to be_nil
    end
  end

  describe "the clock times of a stored series on the nights the clocks change" do
    # The occurrence that starts on the date, of a series first entered on `from`.
    def on(date, from, to)
      day = at(*date)
      found = starting(series("RRULE:FREQ=DAILY", at(*from), at(*to)), day, day.end_of_day).occurrences.first
      [found.starts_at.iso8601, found.ends_at.iso8601]
    end

    spring = [2027, 3, 14]
    autumn = [2027, 11, 7]
    {
      "midnight to eight, 7 real hours" =>
        [spring, [2027, 3, 1, 0], [2027, 3, 1, 8], %w[2027-03-14T00:00:00-05:00 2027-03-14T08:00:00-04:00]],
      "midnight to eight, 9 real hours" =>
        [autumn, [2027, 11, 1, 0], [2027, 11, 1, 8], %w[2027-11-07T00:00:00-04:00 2027-11-07T08:00:00-05:00]],
      "ten at night to six over the spring change" =>
        [[2027, 3, 13], [2027, 3, 1, 22], [2027, 3, 2, 6], %w[2027-03-13T22:00:00-05:00 2027-03-14T06:00:00-04:00]],
      "ten at night to six over the autumn change" =>
        [[2027, 11, 6], [2027, 11, 1, 22], [2027, 11, 2, 6], %w[2027-11-06T22:00:00-04:00 2027-11-07T06:00:00-05:00]],
      "1:30 to 2:30, an end the clocks skip" =>
        [spring, [2027, 3, 1, 1, 30], [2027, 3, 1, 2, 30], %w[2027-03-14T01:30:00-05:00 2027-03-14T03:30:00-04:00]],
      "2:30 to 3:30, a start moved onto the end, which keeps its length" =>
        [spring, [2027, 3, 1, 2, 30], [2027, 3, 1, 3, 30], %w[2027-03-14T03:30:00-04:00 2027-03-14T04:30:00-04:00]],
      "2:15 to 2:45, both skipped" =>
        [spring, [2027, 3, 1, 2, 15], [2027, 3, 1, 2, 45], %w[2027-03-14T03:15:00-04:00 2027-03-14T03:45:00-04:00]],
      "0:30 to 1:30, ending at the first 1:30" =>
        [autumn, [2027, 11, 1, 0, 30], [2027, 11, 1, 1, 30], %w[2027-11-07T00:30:00-04:00 2027-11-07T01:30:00-04:00]],
      "1:30 to 2:30 from the first 1:30" =>
        [autumn, [2027, 11, 1, 1, 30], [2027, 11, 1, 2, 30], %w[2027-11-07T01:30:00-04:00 2027-11-07T02:30:00-05:00]],
      "Friday 10:00 to Monday 10:00" =>
        [[2027, 3, 12], [2027, 3, 5, 10], [2027, 3, 8, 10], %w[2027-03-12T10:00:00-05:00 2027-03-15T10:00:00-04:00]],
      "eight to eleven, unmoved" =>
        [autumn, [2027, 11, 1, 8], [2027, 11, 1, 11], %w[2027-11-07T08:00:00-05:00 2027-11-07T11:00:00-05:00]]
    }.each do |name, (date, from, to, times)|
      it "is #{name}" do
        expect(on(date, from, to)).to eq(times)
      end
    end

    it "keeps the series' own end on its own start, where the clock face would pick the other 1:30" do
      own = series("RRULE:FREQ=DAILY", at(2027, 11, 7, 0, 30), at(2027, 11, 7, 1, 30) + 1.hour)
      expect(times(starting(own, at(2027, 11, 7), at(2027, 11, 8, 12))).size).to eq(2)
      expect(starting(own, at(2027, 11, 7), at(2027, 11, 8, 12)).occurrences.map { |o| o.ends_at.iso8601 })
        .to eq(%w[2027-11-07T01:30:00-05:00 2027-11-08T01:30:00-05:00])
    end

    it "keeps the seconds of the end, on the clock of the series' own zone" do
      paris = ActiveSupport::TimeZone["Europe/Paris"]
      daily = series("RRULE:FREQ=DAILY", paris.local(2027, 3, 1, 0), paris.local(2027, 3, 1, 8, 0, 30))
      found = starting(daily, paris.local(2027, 3, 28), paris.local(2027, 3, 28, 12)).occurrences.first
      expect(found.ends_at.iso8601).to eq("2027-03-28T08:00:30+02:00")
    end

    it "keeps the end's clock time of one that starts at a skipped time and ends after it, though it gets shorter" do
      expect(on([2027, 3, 14], [2027, 3, 1, 2, 30], [2027, 3, 1, 3, 45]))
        .to eq(%w[2027-03-14T03:30:00-04:00 2027-03-14T03:45:00-04:00])
    end

    it "keeps the clock times entered on a change night on the other nights" do
      expect(on([2027, 3, 15], [2027, 3, 14, 0], [2027, 3, 14, 8]))
        .to eq(%w[2027-03-15T00:00:00-04:00 2027-03-15T08:00:00-04:00])
    end

    it "keeps the real length of one that starts at the second 1:30, whose end is not after the first" do
      second = at(2027, 11, 7, 1, 30) + 1.hour
      daily = series("RRULE:FREQ=DAILY", second, second + 1.hour)
      expect(starting(daily, at(2027, 11, 7), at(2027, 11, 8, 12)).occurrences.map { |o| o.ends_at.iso8601 })
        .to eq(%w[2027-11-07T02:30:00-05:00 2027-11-08T02:30:00-05:00])
    end
  end
end
