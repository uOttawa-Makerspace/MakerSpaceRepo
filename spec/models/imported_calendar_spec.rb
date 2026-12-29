# frozen_string_literal: true

require "rails_helper"

# An ICS feed read onto the same engine as the stored events. The fetch is stubbed at the boundary (IcsFetcher.get);
# the fixtures are calendars that cross a clock change, and here the instants are the ones the files mean: both 2027
# clock changes (forward 2027-03-14, back 2027-11-07).
RSpec.describe ImportedCalendar do
  include ActiveSupport::Testing::TimeHelpers

  let(:url) { "https://calendar.example.test/private/secret-token/feed.ics" }
  let(:toronto) { ActiveSupport::TimeZone["America/Toronto"] }
  let(:everything) { Time.utc(2027, 1, 1)..Time.utc(2028, 12, 31) }

  around { |example| travel_to(Time.utc(2027, 2, 1, 12)) { example.run } }

  def fixture(name) = Rails.root.join("spec/fixtures/files/ics/#{name}.ics").read

  def serve(body)
    allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(body)
  end

  def ics(*vevents)
    (["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN"] + vevents.flatten + ["END:VCALENDAR"]).join("\r\n") + "\r\n"
  end

  def vevent(uid, *lines) = ["BEGIN:VEVENT", "UID:#{uid}", "DTSTAMP:20270101T000000Z", *lines, "END:VEVENT"]

  def entries_of(body, **options)
    serve(body)
    described_class.load(url, name: "Hours", color: "#123456", **options).entries
  end

  def entry(entries, uid, recurrence_id: nil) = entries.find { |e| e.uid == uid && e.recurrence_id&.to_i == recurrence_id&.to_i }

  # The Toronto wall times of a series' first occurrences.
  def starts(entry, count: 6)
    entry.series.occurrences_starting_in(everything, limit: count).occurrences
         .map { |occurrence| occurrence.starts_at.in_time_zone(toronto).strftime("%Y-%m-%dT%H:%M") }
  end

  def uid_digest(uid) = Digest::SHA256.hexdigest(uid)[0, 12]

  def reported
    reports = []
    levels = @levels = []
    subscriber = Class.new do
      define_method(:report) do |error, handled:, severity:, context:, source:| # rubocop:disable Lint/UnusedBlockArgument
        reports << [error, context]
        levels << [handled, severity]
      end
    end.new
    Rails.error.subscribe(subscriber)
    yield
    reports
  ensure
    Rails.error.unsubscribe(subscriber)
  end

  describe ".load" do
    it "gives the id (a digest of the link), colour, name and the entries with their display attributes" do
      body = ics(vevent("a", "DTSTART:20270215T150000Z", "DTEND:20270215T160000Z", "SUMMARY:Open", "DESCRIPTION:Walk in"))
      serve(body)
      calendar = described_class.load(url, name: "Hours", color: "#123456")

      expect(calendar).to have_attributes(id: Digest::MD5.hexdigest(url), color: "#123456", name: "Hours")
      expect(calendar).not_to be_failed
      expect(calendar).to be_fetched
      expect(calendar.entries.size).to eq(1)
      expect(calendar.entries.first).to have_attributes(
        uid: "a", key: "a", summary: "Open", description: "Walk in", all_day: false, series: nil,
        starts_at: Time.utc(2027, 2, 15, 15), ends_at: Time.utc(2027, 2, 15, 16)
      )
    end

    it "is failed and not fetched when the server gives no body" do
      serve(nil)
      calendar = described_class.load(url, name: "x", color: "#000")
      expect(calendar).to be_failed
      expect(calendar).not_to be_fetched
      expect(calendar.entries).to eq([])
    end

    it "is failed but fetched for a body that is not a calendar, or cannot be read, and not failed for an empty calendar" do
      serve("<html>sign in</html>")
      expect(described_class.load(url, name: "x", color: "#000")).to be_failed
      serve(ics(vevent("bad", "DTSTART:notadate")))
      unreadable = described_class.load(url, name: "x", color: "#000")
      expect(unreadable).to be_failed
      expect(unreadable).to be_fetched
      expect(unreadable.entries).to eq([])
      serve(ics)
      expect(described_class.load(url, name: "x", color: "#000")).not_to be_failed
    end

    it "logs only the host of a link, never its path" do
      serve(ics(vevent("bad", "DTSTART:notadate")))
      logged = []
      allow(Rails.logger).to receive(:error) { |message| logged << message }
      described_class.load(url, name: "x", color: "#000")
      expect(logged.join).to match(/ICS parse error for calendar\.example\.test: /)
      expect(logged.join).not_to match(/secret-token|feed\.ics/)
    end

    it "is failed and fetched when the link may not be fetched, without any request" do
      calendar = described_class.load("http://127.0.0.1/feed.ics", name: "x", color: "#000")
      expect(calendar).to be_failed
      expect(calendar).to be_fetched
      expect(a_request(:any, /./)).not_to have_been_made
    end
  end

  describe "a calendar in the Toronto zone" do
    let(:entries) { entries_of(fixture("toronto_tzid")) }

    it "keeps the wall time across both clock changes (a time that does not exist moves forward, a repeated one is listed once)" do
      expect(starts(entry(entries, "spring-0230@ics.test"))).to eq(%w[2027-03-07T02:30 2027-03-14T03:30 2027-03-21T02:30 2027-03-28T02:30 2027-04-04T02:30 2027-04-11T02:30])
      expect(starts(entry(entries, "fall-0130@ics.test"), count: 4)).to eq(%w[2027-10-31T01:30 2027-11-07T01:30 2027-11-14T01:30 2027-11-21T01:30])
    end

    it "has the length of the event" do
      series = entry(entries, "spring-0230@ics.test").series
      occurrence = series.occurrences_starting_in(everything, limit: 2).occurrences.last
      expect(occurrence.ends_at - occurrence.starts_at).to eq(3600)
    end
  end

  describe "all-day and floating times, whatever the zone of the process" do
    def in_process_zone(zone)
      original = ENV["TZ"]
      ENV["TZ"] = zone
      yield
    ensure
      ENV["TZ"] = original
    end

    def only(*lines) = entries_of(ics(vevent("one", *lines, "SUMMARY:One"))).sole

    %w[UTC America/Toronto America/Vancouver].each do |zone|
      context "when the process zone is #{zone}" do
        around { |example| in_process_zone(zone) { example.run } }

        it "keeps all-day dates on their Toronto days, the end being the next date, on the clock-change days too" do
          [["20270301", "20270302", [3, 1], [3, 2]], ["20270301", "20270304", [3, 1], [3, 4]],
           ["20270314", "20270315", [3, 14], [3, 15]],
           ["20271107", "20271108", [11, 7], [11, 8]]].each do |first, after, from, to|
            expect(only("DTSTART;VALUE=DATE:#{first}", "DTEND;VALUE=DATE:#{after}"))
              .to have_attributes(all_day: true, starts_at: toronto.local(2027, *from),
                                  ends_at: toronto.local(2027, *to))
          end
        end

        it "keeps the dates of an all-day series, its exception and its end" do
          series = only("DTSTART;VALUE=DATE:20271029", "DTEND;VALUE=DATE:20271030", "RRULE:FREQ=WEEKLY;UNTIL=20271119",
                        "EXDATE;VALUE=DATE:20271105")
          expect(starts(series)).to eq(%w[2027-10-29T00:00 2027-11-12T00:00 2027-11-19T00:00])
        end

        it "reads floating times as Toronto wall time, on the clock-change days too" do
          [[3, 1], [3, 14], [11, 7]].each do |month, day|
            date = format("2027%<month>02d%<day>02d", month: month, day: day)
            expect(only("DTSTART:#{date}T090000", "DTEND:#{date}T170000"))
              .to have_attributes(all_day: false, starts_at: toronto.local(2027, month, day, 9),
                                  ends_at: toronto.local(2027, month, day, 17))
          end
        end

        it "keeps a floating series, its exception and its end in Toronto wall time" do
          entry = only("DTSTART:20271029T090000", "DTEND:20271029T100000", "RRULE:FREQ=WEEKLY;UNTIL=20271119T235959",
                       "EXDATE:20271105T090000")
          occurrences = entry.series.occurrences_starting_in(everything, limit: 6).occurrences
          expect(starts(entry)).to eq(%w[2027-10-29T09:00 2027-11-12T09:00 2027-11-19T09:00])
          expect(occurrences.map { |o| o.ends_at - o.starts_at }).to all(eq(3600))
        end

        it "leaves a timed event on its own instant" do
          expect(only("DTSTART:20270315T150000Z", "DTEND:20270315T160000Z"))
            .to have_attributes(all_day: false, starts_at: Time.utc(2027, 3, 15, 15),
                                ends_at: Time.utc(2027, 3, 15, 16))
        end
      end
    end
  end

  describe "a calendar in the Europe/Paris zone" do
    let(:entries) { entries_of(fixture("paris_tzid")) }

    # Paris changes its clocks on 2027-03-28 and 2027-10-31, Toronto on 2027-03-14 and 2027-11-07, so in between 09:00
    # in Paris is 04:00 in Toronto.
    it "repeats 09:00 in Paris, which is 04:00 Toronto time for two weeks after each Toronto change" do
      expect(entry(entries, "paris-spring@ics.test").starts_at.time_zone.name).to eq("Europe/Paris")
      expect(starts(entry(entries, "paris-spring@ics.test"), count: 4)).to eq(%w[2027-03-07T03:00 2027-03-14T04:00 2027-03-21T04:00 2027-03-28T03:00])
      expect(starts(entry(entries, "paris-fall@ics.test"), count: 4)).to eq(%w[2027-10-24T03:00 2027-10-31T04:00 2027-11-07T03:00 2027-11-14T03:00])
    end
  end

  describe "a calendar with a Windows zone name and its own VTIMEZONE" do
    let(:entries) { entries_of(fixture("windows_timezone")) }

    it "reads the zone as Eastern time and keeps the wall time across the clock changes" do
      spring = entry(entries, "windows-spring@ics.test")
      expect(spring.starts_at.time_zone.name).to eq("America/New_York")
      expect(starts(spring, count: 3)).to eq(%w[2027-03-07T02:30 2027-03-14T03:30 2027-03-21T02:30])
      expect(starts(entry(entries, "windows-fall@ics.test"), count: 3)).to eq(%w[2027-10-31T01:30 2027-11-07T01:30 2027-11-14T01:30])
    end
  end

  describe "a calendar with no zone (floating times)" do
    it "reads the times as Toronto wall time" do
      entries = entries_of(fixture("floating"))
      expect(entry(entries, "floating-spring@ics.test").starts_at).to eq(toronto.local(2027, 3, 7, 2, 30))
      expect(entry(entries, "floating-spring@ics.test").starts_at.time_zone).to eq(toronto)
      expect(starts(entry(entries, "floating-fall@ics.test"), count: 3)).to eq(%w[2027-10-31T01:30 2027-11-07T01:30 2027-11-14T01:30])
    end
  end

  describe "all-day series (VALUE=DATE)" do
    let(:entries) { entries_of(fixture("all_day")) }

    it "is all day, one Toronto day long, with whole days across the clock change" do
      spring = entry(entries, "allday-spring@ics.test")
      expect(spring).to have_attributes(all_day: true, starts_at: toronto.local(2027, 3, 7), ends_at: toronto.local(2027, 3, 8))
      change_day = spring.series.occurrences_starting_in(everything, limit: 2).occurrences.last
      expect(change_day.starts_at).to eq(toronto.local(2027, 3, 14))
      expect(change_day.ends_at).to eq(toronto.local(2027, 3, 15))
      expect(change_day.all_day).to be(true)
    end

    it "leaves out a date exclusion (the Toronto midnight of that day)" do
      fall = entry(entries, "allday-fall@ics.test")
      expect(starts(fall, count: 3)).to eq(%w[2027-10-31T00:00 2027-11-14T00:00 2027-11-21T00:00])
    end

    it "gives an all-day event with no end a one-day length" do
      entries = entries_of(ics(vevent("day", "DTSTART;VALUE=DATE:20270315", "SUMMARY:Closed", "RRULE:FREQ=DAILY;COUNT=2")))
      series = entries.first.series
      expect(entries.first.ends_at).to eq(toronto.local(2027, 3, 16))
      expect(series.occurrences_starting_in(everything, limit: 1).occurrences.first.all_day).to be(true)
    end
  end

  describe "an exclusion in the hour the clocks repeat" do
    let(:entries) { entries_of(fixture("exdate_repeated_hour")) }

    # The 01:30 of the change day is listed once, at its first instant (05:30Z). An exclusion of that instant, or of the
    # zoned wall time (which is the first one), removes the day; one of the second instant (06:30Z) is a different
    # instant and removes nothing.
    it "removes the day for the first 01:30 and the zoned wall time, and keeps it for the second 01:30" do
      expect(starts(entry(entries, "exdate-first@ics.test"), count: 3)).to eq(%w[2027-10-31T01:30 2027-11-14T01:30 2027-11-21T01:30])
      expect(starts(entry(entries, "exdate-local@ics.test"), count: 3)).to eq(%w[2027-10-31T01:30 2027-11-14T01:30 2027-11-21T01:30])
      expect(starts(entry(entries, "exdate-utc@ics.test"), count: 3)).to eq(%w[2027-10-31T01:30 2027-11-07T01:30 2027-11-14T01:30])
    end
  end

  describe "a modified instance (RECURRENCE-ID)" do
    let(:entries) { entries_of(fixture("recurrence_id_moved")) }

    it "excludes the original instant from the series and lists the moved instance once, as an event of its own" do
      expect(starts(entry(entries, "moved@ics.test"), count: 4)).to eq(%w[2027-03-07T10:00 2027-03-21T10:00 2027-03-28T10:00 2027-04-04T10:00])
      moved = entry(entries, "moved@ics.test", recurrence_id: toronto.local(2027, 3, 14, 10))
      expect(moved).to have_attributes(summary: "Sunday class (moved to Monday)", starts_at: toronto.local(2027, 3, 15, 14), series: nil,
                                       key: "moved@ics.test_1805032800")
      expect(entries.size).to eq(2)
    end
  end

  describe "a cancelled instance and a cancelled series (STATUS:CANCELLED)" do
    let(:entries) { entries_of(fixture("recurrence_id_cancelled")) }

    it "leaves the cancelled instance out of the series, draws nothing for it, and drops the cancelled series" do
      expect(entries.map(&:uid)).to eq(["cancelled@ics.test"])
      expect(starts(entries.first, count: 4)).to eq(%w[2027-03-07T10:00 2027-03-21T10:00 2027-03-28T10:00 2027-04-04T10:00])
    end
  end

  describe "a series with an end (UNTIL)" do
    let(:entries) { entries_of(fixture("until")) }

    it "keeps the last day of a date UNTIL" do
      expect(starts(entry(entries, "until-date@ics.test"))).to eq(%w[2027-03-07T00:00 2027-03-14T00:00 2027-03-21T00:00 2027-03-28T00:00])
    end

    it "keeps the occurrence a UTC UNTIL names" do
      expect(starts(entry(entries, "until-utc@ics.test"))).to eq(%w[2027-03-07T10:00 2027-03-14T10:00 2027-03-21T10:00])
      expect(starts(entry(entries, "until-utc-fall@ics.test"))).to eq(%w[2027-10-31T01:30 2027-11-07T01:30])
    end

    it "keeps the last day of a date UNTIL for a timed series" do
      body = ics(vevent("timed", "DTSTART;TZID=America/Toronto:20270307T100000", "DTEND;TZID=America/Toronto:20270307T110000",
                        "RRULE:FREQ=WEEKLY;BYDAY=SU;UNTIL=20270321", "SUMMARY:Timed"))
      expect(starts(entries_of(body).first)).to eq(%w[2027-03-07T10:00 2027-03-14T10:00 2027-03-21T10:00])
    end
  end

  describe "a series with a COUNT" do
    it "counts the repeated hour once" do
      entries = entries_of(fixture("count"))
      expect(starts(entry(entries, "count-fall@ics.test"))).to eq(%w[2027-10-31T01:30 2027-11-07T01:30 2027-11-14T01:30])
      expect(starts(entry(entries, "count-spring@ics.test"))).to eq(%w[2027-03-07T02:30 2027-03-14T03:30 2027-03-21T02:30])
    end
  end

  describe "a rule with BYSETPOS or BYWEEKNO" do
    let(:entries) { entries_of(fixture("bysetpos")) }

    it "applies BYSETPOS (the last weekday of the month, the second Sunday, the first Sunday)" do
      expect(starts(entry(entries, "last-weekday@ics.test"), count: 4)).to eq(%w[2027-02-26T09:00 2027-03-31T09:00 2027-04-30T09:00 2027-05-31T09:00])
      expect(starts(entry(entries, "second-sunday-march@ics.test"), count: 4)).to eq(%w[2027-02-14T02:30 2027-03-14T03:30 2027-04-11T02:30 2027-05-09T02:30])
      expect(starts(entry(entries, "first-sunday-november@ics.test"), count: 3)).to eq(%w[2027-10-03T01:30 2027-11-07T01:30 2027-12-05T01:30])
    end

    it "applies BYWEEKNO" do
      body = ics(vevent("week", "DTSTART;TZID=America/Toronto:20270104T090000", "DTEND;TZID=America/Toronto:20270104T100000",
                        "RRULE:FREQ=YEARLY;BYWEEKNO=3;BYDAY=MO;COUNT=2", "SUMMARY:Week 3"))
      expect(starts(entries_of(body).first, count: 3)).to eq(%w[2027-01-18T09:00 2028-01-17T09:00])
    end
  end

  describe "a series whose events have no end" do
    it "ends each one at its start" do
      body = ics(vevent("noend", "DTSTART:20270215T150000Z", "SUMMARY:Open ended", "RRULE:FREQ=DAILY;COUNT=2"))
      entry = entries_of(body).sole

      expect(entry.ends_at).to eq(entry.starts_at)
      occurrences = entry.series.occurrences_starting_in(everything, limit: 2).occurrences
      expect(occurrences.map { |o| o.ends_at - o.starts_at }).to eq([0, 0])
    end
  end

  describe "a list of weekdays" do
    ["FREQ=WEEKLY;BYDAY=MO,TU,TH;COUNT=6", "FREQ=MONTHLY;BYDAY=1MO,-1FR;COUNT=6"].each do |rule|
      it "is read without a report: #{rule}" do
        entries = nil
        event = vevent("days", "DTSTART:20270201T150000Z", "SUMMARY:Days", "RRULE:#{rule}")
        reports = reported { entries = entries_of(ics(event)) }
        expect(reports).to eq([])
        expect(entries.sole.series).not_to be_nil
      end
    end
  end

  describe "what is left out" do
    it "drops a single event that ended more than two months ago and keeps a series that has not ended" do
      body = ics(
        vevent("old", "DTSTART:20261001T150000Z", "DTEND:20261001T160000Z", "SUMMARY:Old"),
        vevent("rec", "DTSTART:20261001T150000Z", "DTEND:20261001T160000Z", "SUMMARY:Rec", "RRULE:FREQ=DAILY")
      )
      expect(entries_of(body).map(&:uid)).to eq(["rec"])
    end

    it "drops a series by its UNTIL or COUNT only when its last occurrence was more than two months ago" do
      stamp = "DTSTART:20261001T150000Z"
      body = ics(
        vevent("until-old", stamp, "SUMMARY:A", "RRULE:FREQ=DAILY;UNTIL=20261010T150000Z"),
        vevent("count-old", stamp, "SUMMARY:B", "RRULE:FREQ=WEEKLY;COUNT=3"),
        vevent("until-recent", stamp, "SUMMARY:C", "RRULE:FREQ=DAILY;UNTIL=20270120T150000Z"),
        vevent("count-straddles", stamp, "SUMMARY:D", "RRULE:FREQ=WEEKLY;COUNT=40"),
        vevent("count-huge", stamp, "SUMMARY:E", "RRULE:FREQ=YEARLY;COUNT=5000")
      )
      expect(entries_of(body).map(&:uid)).to eq(%w[until-recent count-straddles count-huge])
    end

    it "lists a recent modified instance of a series that ended, and one whose master is not in the feed" do
      body = ics(
        vevent("rec", "DTSTART:20261001T150000Z", "DTEND:20261001T160000Z", "SUMMARY:Weekly", "RRULE:FREQ=WEEKLY;COUNT=3"),
        vevent("rec", "RECURRENCE-ID:20261008T150000Z", "DTSTART:20270108T170000Z", "DTEND:20270108T180000Z", "SUMMARY:Moved"),
        vevent("orphan", "RECURRENCE-ID;VALUE=DATE:20270112", "DTSTART;VALUE=DATE:20270112", "DTEND;VALUE=DATE:20270113", "SUMMARY:Alone"),
        vevent("ancient", "RECURRENCE-ID:20260101T150000Z", "DTSTART:20260101T170000Z", "SUMMARY:Ancient")
      )
      expect(entries_of(body).map(&:summary)).to eq(%w[Moved Alone])
    end

    it "keeps single events and modified instances without an end, judging their age by the start" do
      body = ics(
        vevent("day", "DTSTART;VALUE=DATE:20270112", "SUMMARY:All day"),
        vevent("old", "DTSTART:20261001T150000Z", "SUMMARY:Old")
      )
      expect(entries_of(body).map(&:summary)).to eq(["All day"])
    end

    it "reports an event with no start and leaves it out, and still lists the others" do
      body = ics(
        vevent("fine", "DTSTART:20270215T150000Z", "DTEND:20270215T160000Z", "SUMMARY:Fine"),
        vevent("nostart", "DTEND:20270215T160000Z", "SUMMARY:Broken", "RRULE:FREQ=DAILY;COUNT=2"),
        vevent("rec", "DTSTART:20270215T150000Z", "DTEND:20270215T160000Z", "SUMMARY:Weekly", "RRULE:FREQ=WEEKLY;COUNT=4"),
        vevent("rec", "RECURRENCE-ID:20270222T150000Z", "DTEND:20270222T180000Z", "SUMMARY:No start")
      )
      entries = nil
      reports = reported { entries = entries_of(body) }
      expect(entries.map(&:uid)).to eq(%w[fine rec])
      expect(reports.size).to eq(1)
      expect(reports.first.last).to include(calendar: Digest::MD5.hexdigest(url), kinds: { "ICS event has no usable start" => 2 },
                                            event_uids: %w[nostart rec].map { |uid| uid_digest(uid) })
    end

    # One example per class of rule that fails the checks stored rules pass: it is reported once (event uid and calendar
    # digest, never the link or the rule) and the event is shown once, at its own start, as a single event.
    {
      "a value out of range" => "FREQ=DAILY;BYYEARDAY=400",
      "a month out of range" => "FREQ=YEARLY;BYMONTH=13",
      "a day of the month of 0" => "FREQ=MONTHLY;BYMONTHDAY=0",
      "a day of the month of 32" => "FREQ=MONTHLY;BYMONTHDAY=32",
      "a week number of 0" => "FREQ=YEARLY;BYWEEKNO=0",
      "a week number of 54" => "FREQ=YEARLY;BYWEEKNO=54",
      "a set position of 0" => "FREQ=MONTHLY;BYDAY=MO;BYSETPOS=0",
      "a set position of 367" => "FREQ=MONTHLY;BYDAY=MO;BYSETPOS=367",
      "a weekday ordinal of 0" => "FREQ=MONTHLY;BYDAY=0MO",
      "a weekday ordinal of 54" => "FREQ=MONTHLY;BYDAY=54MO",
      "a monthly weekday ordinal of 53" => "FREQ=MONTHLY;BYDAY=53MO",
      "a yearly weekday ordinal of 53 in a month" => "FREQ=YEARLY;BYMONTH=2;BYDAY=53MO",
      "a date that never comes" => "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30",
      "a count of 0" => "FREQ=DAILY;COUNT=0",
      "an interval of 0" => "FREQ=WEEKLY;INTERVAL=0",
      "a rule finer than daily" => "FREQ=HOURLY"
    }.each do |label, rule|
      it "reports #{label} and shows the event once, at its own start, with the rest of the feed intact" do
        body = ics(
          vevent("odd", "DTSTART:20270215T150000Z", "DTEND:20270215T160000Z", "SUMMARY:Odd", "RRULE:#{rule}"),
          vevent("fine", "DTSTART:20270215T150000Z", "SUMMARY:Fine", "RRULE:FREQ=WEEKLY")
        )
        calendar = nil
        reports = reported { serve(body); calendar = described_class.load(url, name: "x", color: "#000") }
        expect(calendar).not_to be_failed
        expect(calendar.entries.map(&:uid)).to eq(%w[odd fine])
        expect(calendar.entries.first).to have_attributes(series: nil, starts_at: Time.utc(2027, 2, 15, 15), ends_at: Time.utc(2027, 2, 15, 16))
        expect(calendar.entries.last.series).not_to be_nil
        expect(reports.size).to eq(1)
        expect(reports.first.last).to include(calendar: Digest::MD5.hexdigest(url), event_uids: [uid_digest("odd")])
        expect(reports.first.last[:kinds].values).to eq([1])
        expect(reports.first.first.message).not_to include(rule, "secret-token")
        expect(reports.first.last.to_s).not_to include(rule, "secret-token")
      end
    end

    it "reports an event that raises while it is read, leaves out only that event, and never empties the feed" do
      body = ics(
        vevent("boom", "DTSTART:20270215T150000Z", "SUMMARY:Boom", "RRULE:FREQ=WEEKLY"),
        vevent("fine", "DTSTART:20270215T150000Z", "SUMMARY:Fine", "RRULE:FREQ=WEEKLY")
      )
      original = RecurringSeries.method(:from_ics)
      allow(RecurringSeries).to receive(:from_ics) { |master, *rest, **options| master.uid.to_s == "boom" ? raise(TypeError, "bug") : original.call(master, *rest, **options) }
      calendar = nil
      reports = reported { serve(body); calendar = described_class.load(url, name: "x", color: "#000") }
      expect(calendar).not_to be_failed
      expect(calendar.entries.map(&:uid)).to eq(["fine"])
      expect(reports.map { |error, context| [error.class, context[:kinds], context[:event_uids]] })
        .to eq([[ImportedCalendar::Problem, { "TypeError" => 1 }, [uid_digest("boom")]]])
      expect(reports.first.first.message).not_to include("bug")
    end

    it "keeps the first events of a feed with too many, and reports it once" do
      stub_const("ImportedCalendar::MAX_EVENTS", 2)
      body = ics(3.times.map { |i| vevent("e#{i}", "DTSTART:20270215T150000Z", "SUMMARY:E#{i}") })
      entries = nil
      reports = reported { entries = entries_of(body) }
      expect(entries.map(&:uid)).to eq(%w[e0 e1])
      expect(reports.map { |_, context| context.values_at(:kinds, :event_uids) })
        .to eq([[{ "too many events" => 1 }, []]])
      expect(@levels).to eq([[true, :warning]])
    end

    it "reads a zone name that is neither IANA nor Windows as Toronto and reports it once per feed, not per event" do
      body = ics(
        vevent("a", "DTSTART;TZID=Nowhere/Land:20270215T090000", "SUMMARY:A"),
        vevent("b", "DTSTART;TZID=Nowhere/Land:20270216T090000", "DTEND;TZID=Nowhere/Land:20270216T100000", "SUMMARY:B"),
        vevent("c", "DTSTART;TZID=Elsewhere:20270217T090000", "SUMMARY:C")
      )
      entries = nil
      reports = reported { entries = entries_of(body) }
      expect(entries.size).to eq(3)
      expect(reports.size).to eq(1)
      expect(reports.first.last[:kinds]).to eq({ "unknown time zone" => 2 })
    end
  end

  describe "what is reported" do
    it "is nothing for a feed that reads cleanly" do
      body = ics(vevent("a", "DTSTART:20270215T150000Z", "SUMMARY:Fine", "RRULE:FREQ=WEEKLY"))
      expect(reported { entries_of(body) }).to eq([])
    end

    it "names at most five events, and counts them all" do
      body = ics((1..7).map { |i| vevent("n#{i}", "SUMMARY:No start") })
      reports = reported { entries_of(body) }
      expect(reports.first.last[:event_uids]).to eq((1..5).map { |i| uid_digest("n#{i}") })
      expect(reports.first.last[:kinds]).to eq("ICS event has no usable start" => 7)
      expect(reports.first.first.message).to eq("Problems in an imported calendar: 7")
    end

    it "counts every kind of problem in its message, not only events" do
      stub_const("ImportedCalendar::MAX_EVENTS", 1)
      body = ics(vevent("a", "DTSTART;TZID=Nowhere/Land:20270215T090000", "SUMMARY:A"), vevent("b", "SUMMARY:B"))
      reports = reported { entries_of(body) }
      expect(reports.map { |error, context| [error.message, context[:kinds]] })
        .to eq([["Problems in an imported calendar: 2", { "too many events" => 1, "unknown time zone" => 1 }]])
    end

    it "is a handled warning for a feed that cannot be parsed" do
      reports = reported { entries_of(ics(vevent("bad", "DTSTART:notadate"))) }
      expect(reports.first.last).to eq(calendar: Digest::MD5.hexdigest(url), kinds: {}, event_uids: [])
      expect(@levels).to eq([[true, :warning]])
    end
  end

  describe "a calendar before it is read, and one whose fetch raises" do
    it "has no entries, and is neither failed nor fetched before it is read; a link may be a URI" do
      calendar = described_class.new(URI(url), "Hours", "#123456")
      expect(calendar).to have_attributes(id: Digest::MD5.hexdigest(url), name: "Hours", color: "#123456", entries: [])
      expect(calendar).not_to be_failed
      expect(calendar).not_to be_fetched
    end

    it "is failed with no entries, and logs the host and the kind of error" do
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_raise(SocketError, "no such host")
      logged = []
      allow(Rails.logger).to receive(:error) { |message| logged << message }

      calendar = described_class.load(url, name: "x", color: "#000")

      expect(calendar).to have_attributes(failed?: true, fetched?: true, entries: [])
      expect(logged).to eq(["ICS parse error for calendar.example.test: SocketError"])
    end
  end

  describe "#feed_rows (the occurrences in a calendar window)" do
    def calendar_of(body)
      serve(body)
      described_class.load(url, name: "Hours", color: "#123456")
    end

    it "sends each occurrence of a series, with an id per occurrence, and a moved instance once under its own key" do
      rows = calendar_of(fixture("recurrence_id_moved")).feed_rows(CalendarWindow.new(toronto.local(2027, 3, 1), toronto.local(2027, 4, 1)))
      epoch = ->(*parts) { toronto.local(*parts).to_i }
      expect(rows.map { |row| row.values_at(:id, :start) }).to contain_exactly(
        ["moved@ics.test@#{epoch.call(2027, 3, 7, 10)}", "2027-03-07T10:00:00-05:00"],
        ["moved@ics.test@#{epoch.call(2027, 3, 21, 10)}", "2027-03-21T10:00:00-04:00"],
        ["moved@ics.test@#{epoch.call(2027, 3, 28, 10)}", "2027-03-28T10:00:00-04:00"],
        ["moved@ics.test_#{epoch.call(2027, 3, 14, 10)}", "2027-03-15T14:00:00-04:00"]
      )
      expect(rows).to all(include(groupId: Digest::MD5.hexdigest(url), display: "auto", extendedProps: hash_including(name: "Hours")))
    end

    it "puts the prefix before the title and the page's own properties on the row" do
      body = ics(vevent("one", "DTSTART:20270317T150000Z", "DTEND:20270317T160000Z", "SUMMARY:Once",
                        "DESCRIPTION:Walk in"))
      window = CalendarWindow.new(toronto.local(2027, 3, 14), toronto.local(2027, 3, 21))
      calendar = calendar_of(body)

      row = calendar.feed_rows(window, prefix: "Open: ", props: { kind: "hours" }, color: "#fff").sole
      expect(row).to include(title: "Open: Once", color: "#fff", display: "auto", groupId: calendar.id)
      expect(row[:extendedProps]).to include(name: "Hours", title: "Once", description: "Walk in", kind: "hours")

      plain = calendar.feed_rows(window).sole
      expect(plain[:title]).to eq("Once")
      expect(plain.keys).to contain_exactly(:id, :groupId, :title, :display, :start, :end, :allDay, :extendedProps)
      expect(plain[:extendedProps].keys).to contain_exactly(:name, :description, :occurrenceStart)
    end

    it "has no description and an empty title for an event without them" do
      calendar = calendar_of(ics(vevent("bare", "DTSTART:20270317T150000Z")))
      expect(calendar.entries.sole).to have_attributes(summary: nil, description: nil, uid: "bare")
      week = CalendarWindow.new(toronto.local(2027, 3, 14), toronto.local(2027, 3, 21))
      expect(calendar.feed_rows(week).sole[:title]).to eq("")
      expect(calendar.feed_rows(week, prefix: "Open: ").sole)
        .to include(title: "Open: ", extendedProps: hash_including(title: nil))
    end

    it "gives each occurrence its entry" do
      occurrences = calendar_of(fixture("recurrence_id_moved")).occurrences_in(CalendarWindow.new(toronto.local(2027, 3, 1), toronto.local(2027, 4, 1)))
      expect(occurrences.map { |o| o.entry.key }.uniq).to contain_exactly("moved@ics.test", "moved@ics.test_#{toronto.local(2027, 3, 14, 10).to_i}")
    end

    it "leaves out a one-off outside the window" do
      body = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN", "BEGIN:VEVENT", "UID:one@ics.test", "DTSTAMP:20270101T000000Z",
              "DTSTART:20270317T150000Z", "DTEND:20270317T160000Z", "SUMMARY:Once", "END:VEVENT", "END:VCALENDAR"].join("\r\n")
      calendar = calendar_of(body)
      expect(calendar.feed_rows(CalendarWindow.new(toronto.local(2027, 3, 14), toronto.local(2027, 3, 21))).map { |row| row[:start] })
        .to eq(["2027-03-17T11:00:00-04:00"])
      expect(calendar.feed_rows(CalendarWindow.new(toronto.local(2027, 3, 21), toronto.local(2027, 3, 28)))).to eq([])
    end

    it "ends a one-off with no end at its start" do
      body = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN", "BEGIN:VEVENT", "UID:moment@ics.test", "DTSTAMP:20270101T000000Z",
              "DTSTART:20270317T150000Z", "SUMMARY:Moment", "END:VEVENT", "END:VCALENDAR"].join("\r\n")
      rows = calendar_of(body).feed_rows(CalendarWindow.new(toronto.local(2027, 3, 14), toronto.local(2027, 3, 21)))
      expect(rows.map { |row| row.values_at(:start, :end) }).to eq([%w[2027-03-17T11:00:00-04:00 2027-03-17T11:00:00-04:00]])
    end

    it "gives an all-day one-off with no end its one day, as an all-day series has" do
      body = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN", "BEGIN:VEVENT", "UID:day@ics.test", "DTSTAMP:20270101T000000Z",
              "DTSTART;VALUE=DATE:20270317", "SUMMARY:Away", "END:VEVENT", "END:VCALENDAR"].join("\r\n")
      calendar = calendar_of(body)
      expect(calendar.feed_rows(CalendarWindow.new(toronto.local(2027, 3, 14), toronto.local(2027, 3, 21))).map { |row| row.values_at(:start, :end, :allDay) })
        .to eq([["2027-03-17", "2027-03-18", true]])
      noon = RecurringSeries::Occurrence.new(starts_at: toronto.local(2027, 3, 17, 12), ends_at: toronto.local(2027, 3, 17, 13), all_day: false, entry: nil)
      expect(calendar.occurrences_in(CalendarWindow.new(toronto.local(2027, 3, 17), toronto.local(2027, 3, 18))).map { |o| o.overlaps?(noon) })
        .to eq([true])
    end
  end

  describe ".time_of" do
    def value(line) = Icalendar::Calendar.parse(ics(vevent("a", line))).first.events.first.dtstart

    it "reads a date as midnight in the given zone (Toronto by default)" do
      expect(described_class.time_of(value("DTSTART;VALUE=DATE:20270315"))).to eq(toronto.local(2027, 3, 15))
      paris = ActiveSupport::TimeZone["Europe/Paris"]
      expect(described_class.time_of(value("DTSTART;VALUE=DATE:20270315"), paris)).to eq(paris.local(2027, 3, 15))
    end

    it "keeps the instant and zone of a UTC or zoned time and reads a floating one as Toronto wall time" do
      expect(described_class.time_of(value("DTSTART:20270315T150000Z"))).to eq(Time.utc(2027, 3, 15, 15))
      expect(described_class.time_of(value("DTSTART:20270315T150000Z")).time_zone.name).to eq("UTC")
      expect(described_class.time_of(value("DTSTART:20270315T090000"))).to eq(toronto.local(2027, 3, 15, 9))
      expect(described_class.time_of(value("DTSTART;TZID=Europe/Paris:20270315T090000"))).to eq(Time.utc(2027, 3, 15, 8))
    end

    it "reads a zone name it cannot resolve at its own offset instant, in Toronto" do
      body = ics("BEGIN:VTIMEZONE", "TZID:Custom Zone", "BEGIN:STANDARD", "DTSTART:16010101T000000", "TZOFFSETFROM:+0200", "TZOFFSETTO:+0200", "END:STANDARD",
                 "END:VTIMEZONE", vevent("a", "DTSTART;TZID=Custom Zone:20270315T090000"))
      time = described_class.time_of(Icalendar::Calendar.parse(body).first.events.first.dtstart)
      expect(time).to eq(Time.utc(2027, 3, 15, 7))
      expect(time.time_zone).to eq(toronto)
    end

    it "keeps the minutes and seconds of a floating time" do
      expect(described_class.time_of(value("DTSTART:20270315T093015"))).to eq(toronto.local(2027, 3, 15, 9, 30, 15))
    end

    it "reads a plain Date as midnight" do
      expect(described_class.time_of(Date.new(2027, 3, 15))).to eq(toronto.local(2027, 3, 15))
    end

    it "gives the block the name of a zone it cannot resolve, and only then" do
      names = []
      described_class.time_of(value("DTSTART;TZID=Nowhere/Land:20270315T090000")) { |name| names << name }
      described_class.time_of(value("DTSTART;TZID=Europe/Paris:20270315T090000")) { |name| names << name }
      expect(names).to eq(["Nowhere/Land"])
    end

    it "is nil for no value" do
      expect(described_class.time_of(nil)).to be_nil
    end
  end

  describe "the cached body" do
    let(:store) { ActiveSupport::Cache::MemoryStore.new }
    let(:body) { ics(vevent("a", "DTSTART:20270215T150000Z", "DTEND:20270215T160000Z", "SUMMARY:Private class")) }

    before do
      allow(Rails).to receive(:cache).and_return(store)
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(body)
    end

    def load_calendar(**options) = described_class.load(url, name: "x", color: "#000", **options)

    it "reads the link once for a repeated load within an hour, then again after" do
      2.times { expect(load_calendar.entries.map(&:uid)).to eq(["a"]) }
      travel(59.minutes)
      load_calendar
      expect(IcsFetcher).to have_received(:get).once
      travel(2.minutes)
      load_calendar
      expect(IcsFetcher).to have_received(:get).twice
    end

    it "builds the block once and keeps it" do
      calls = 0
      build = -> { "value #{calls += 1}" }
      expect(2.times.map { described_class.cached(["ics-body", "k"], &build) }).to eq(["value 1", "value 1"])
    end

    it "parses the same body again only after the code that makes entries changed" do
      allow(Icalendar::Calendar).to receive(:parse).and_call_original
      2.times { load_calendar }
      expect(Icalendar::Calendar).to have_received(:parse).once
      stub_const("ImportedCalendar::VERSION", "other code")
      load_calendar
      expect(Icalendar::Calendar).to have_received(:parse).twice
    end

    it "gives the entries of the body it has now, not ones made from an earlier body" do
      load_calendar
      store.delete(["ics-body", Digest::SHA256.hexdigest(url)])
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(body.sub("Private class", "Changed class"))

      expect(load_calendar.entries.map(&:summary)).to eq(["Changed class"])
      expect(store.instance_variable_get(:@data).keys.join).not_to include("Changed class", "Private class")
    end

    it "reads the link again, and keeps the new copy, when refreshed" do
      load_calendar
      newer = body.sub("Private class", "Changed class")
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(newer)
      expect(load_calendar.entries.first.summary).to eq("Private class")
      expect(described_class.refresh(url).entries.first.summary).to eq("Changed class")
      expect(load_calendar.entries.first.summary).to eq("Changed class")
      expect(IcsFetcher).to have_received(:get).twice
    end

    it "makes the entries with the download, so a page neither downloads nor parses after a refresh" do
      described_class.refresh(url)
      expect(Icalendar::Calendar).not_to receive(:parse)
      expect(load_calendar.entries.map(&:uid)).to eq(["a"])
      expect(IcsFetcher).to have_received(:get).once
    end

    it "remembers a download that gave nothing for a few minutes, then asks again" do
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(nil)
      2.times { expect([load_calendar.failed?, load_calendar.fetched?]).to eq([true, false]) }
      expect(IcsFetcher).to have_received(:get).once

      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(body)
      travel(10.minutes)
      expect(load_calendar).to be_failed
      travel(2.minutes)
      expect(load_calendar).not_to be_failed
      expect(IcsFetcher).to have_received(:get).twice
    end

    it "remembers a download that raised, without its text, and logs it once, by host" do
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_raise(IcsFetcher::Refused, "host is not public")
      logged = []
      allow(Rails.logger).to receive(:error) { |message| logged << message }

      2.times { expect([load_calendar.failed?, load_calendar.fetched?, load_calendar.entries]).to eq([true, true, []]) }

      expect(IcsFetcher).to have_received(:get).once
      expect(logged).to eq(["ICS parse error for #{IcsFetcher.host(url)}: IcsFetcher::Refused"])
      expect(store.read(["ics-body", Digest::SHA256.hexdigest(url)])).to eq(:error)
    end

    it "remembers the latest failure from when it happened, and logs a refresh that fails by host" do
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(nil)
      expect(load_calendar).to be_failed
      travel(10.minutes)
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_raise(SocketError, "no such host")
      logged = []
      allow(Rails.logger).to receive(:error) { |message| logged << message }
      described_class.refresh(url)
      travel(5.minutes)

      expect([load_calendar.failed?, load_calendar.fetched?]).to eq([true, true])
      expect(IcsFetcher).to have_received(:get).twice
      expect(logged).to eq(["ICS parse error for #{IcsFetcher.host(url)}: SocketError"])
    end

    it "leaves out every download time, not only the first" do
      second = vevent("b", "DTSTART:20270216T150000Z")
      two = lambda do |time|
        ics(vevent("a", "DTSTART:20270215T150000Z"), second.map { |line| line.sub(/DTSTAMP:.*/, "DTSTAMP:#{time}") })
      end
      allow(Icalendar::Calendar).to receive(:parse).and_call_original
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10)
        .and_return(two.call("20270101T000000Z"), two.call("20270101T001000Z"))

      described_class.refresh(url)
      expect(described_class.refresh(url).entries.map(&:uid)).to eq(%w[a b])
      expect(Icalendar::Calendar).to have_received(:parse).once
    end

    it "gives the entries a new hour at each refresh, so a page does not parse them between two runs" do
      described_class.refresh(url)
      expect(Icalendar::Calendar).not_to receive(:parse)
      travel(50.minutes)
      described_class.refresh(url)
      travel(11.minutes)

      expect(load_calendar.entries.map(&:uid)).to eq(["a"])
    end

    # Solid Cache, as production has it: during a request it remembers what it read, a miss too. The in-memory store
    # does not.
    describe "with a request's own cache in front of it" do
      let(:store) { SolidCache::Store.new(expiry_method: :job) }

      before { ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/cache_schema.rb") } }

      it "does not write a failure over a copy made while the request was downloading" do
        allow(IcsFetcher).to receive(:get).with(url, timeout: 10) do
          store.with_local_cache { described_class.keep(described_class.body_key(url), body) }
          raise SocketError, "no such host"
        end

        store.with_local_cache { expect(load_calendar).to be_failed }

        expect(load_calendar).not_to be_failed
      end
    end

    it "forgets a remembered failure of a link, and keeps a good copy" do
      good = "https://calendar.example/good.ics"
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(nil, body)
      allow(IcsFetcher).to receive(:get).with(good, timeout: 10).and_return(body)
      expect(load_calendar).to be_failed
      described_class.body(good)

      described_class.forget_failures([{ link: "not a text" }, url, good])

      expect(load_calendar).not_to be_failed
      described_class.body(good)
      expect(IcsFetcher).to have_received(:get).with(good, timeout: 10).once
    end

    it "asks a failed link again when refreshed" do
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(nil, body)
      expect(load_calendar).to be_failed
      expect(described_class.refresh(url)).not_to be_failed
      expect(load_calendar.entries.map(&:uid)).to eq(["a"])
      expect(IcsFetcher).to have_received(:get).twice
    end

    it "shows the last good copy while downloads fail, until it is an hour old" do
      described_class.refresh(url)
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_raise(SocketError, "no such host")
      travel(30.minutes)
      expect(described_class.refresh(url)).not_to be_failed
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(nil)
      travel(29.minutes)
      described_class.refresh(url)
      expect([load_calendar.failed?, load_calendar.entries.map(&:uid)]).to eq([false, ["a"]])

      travel(2.minutes)
      expect(load_calendar).to be_failed
    end

    it "keeps the body and the entries encrypted, under keys that do not hold the link",
       mutant_expression: ["ImportedCalendar", "ImportedCalendar.cipher"] do
      load_calendar
      data = store.instance_variable_get(:@data)
      expect(data.keys.size).to eq(2)
      expect(data.keys.join).not_to include("secret-token")
      expect(data.keys).to include("ics-body/#{Digest::SHA256.hexdigest(url)}")

      raw = store.read(["ics-body", Digest::SHA256.hexdigest(url)])
      expect(raw).to be_a(String)
      expect(raw).not_to include("Private class", "BEGIN:VCALENDAR")
      expect(described_class.cipher("ics-body").decrypt_and_verify(raw)).to eq(body)
      entries_key = data.keys.find { |key| key.start_with?("ics-entries/") }
      expect(entries_key).to match(%r{\Aics-entries/\h{64}/\h{64}/\h{64}\z})
      expect(data[entries_key].value.to_s).not_to include("Private class")
    end

    it "does not parse or expand a feed it already has the entries of, and the entries equal the first read" do
      rec = ics(vevent("rec", "DTSTART:20270215T150000Z", "DTEND:20270215T160000Z", "SUMMARY:Weekly", "RRULE:FREQ=WEEKLY;COUNT=5", "EXDATE:20270222T150000Z"))
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(rec)
      first = load_calendar.entries
      expect(Icalendar::Calendar).not_to receive(:parse)
      expect(RecurringSeries).not_to receive(:from_ics)
      again = load_calendar.entries
      expect(again.map { |e| [e.uid, e.starts_at, e.series.rule] }).to eq(first.map { |e| [e.uid, e.starts_at, e.series.rule] })
      expect(again.first.series.occurrences_starting_in(everything, limit: 10).occurrences.size).to eq(4)
    end

    it "keeps the entries of a feed of which only the time of the download changed" do
      stamped = ->(time, note) { body.sub("DTSTAMP:20270101T000000Z", "DTSTAMP:#{time}\r\nDESCRIPTION:Room\r\n #{note}") }
      allow(Icalendar::Calendar).to receive(:parse).and_call_original
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10)
        .and_return(stamped.call("20270101T000000Z", "DTSTAMP:1"), stamped.call("20270101T001000Z", "DTSTAMP:1"),
                    stamped.call("20270101T002000Z", "DTSTAMP:2"))

      2.times do
        expect(load_calendar.entries.map(&:uid)).to eq(["a"])
        store.delete(["ics-body", Digest::SHA256.hexdigest(url)])
      end
      expect(Icalendar::Calendar).to have_received(:parse).once
      # a folded line of a description that looks like one is not one
      expect(load_calendar.entries.map(&:description)).to eq(["RoomDTSTAMP:2"])
      expect(Icalendar::Calendar).to have_received(:parse).twice
    end

    it "keeps the entries per link and body" do
      other = "https://calendar.example/two.ics"
      allow(IcsFetcher).to receive(:get).with(other, timeout: 10).and_return(body)
      allow(Icalendar::Calendar).to receive(:parse).and_call_original

      load_calendar
      described_class.load(other, name: "x", color: "#000")

      expect(Icalendar::Calendar).to have_received(:parse).twice
    end

    it "keeps each link's own entries when the bodies differ by a line that is not a plain download time" do
      links = { url => "One", "https://calendar.example/two.ics" => "Two" }
      links.each do |link, summary|
        event = vevent("a", "DTSTART:20270215T150000Z", "DTSTAMP;;SUMMARY:#{summary}")
        allow(IcsFetcher).to receive(:get).with(link, timeout: 10).and_return(ics(event))
      end

      summaries = links.keys.map { |link| described_class.load(link, name: "x", color: "#000").entries.map(&:summary) }

      expect(summaries).to eq([["One"], ["Two"]])
    end

    it "does not leave out a stamp that is folded or cannot be read" do
      stamps = ["DTSTAMP:20270101T000000Z\r\n 1", "DTSTAMP:20270101T000000Z\r\n 2", "DTSTAMP:soon", "DTSTAMP:later",
                "DTSTAMP;;COLOR:20270101T000000Z", "DTSTAMP;;COLOR:20270102T000000Z"]
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10)
        .and_return(*stamps.map { |stamp| body.sub("DTSTAMP:20270101T000000Z", stamp) })
      allow(Icalendar::Calendar).to receive(:parse).and_call_original

      stamps.size.times do
        load_calendar
        store.delete(["ics-body", Digest::SHA256.hexdigest(url)])
      end

      expect(Icalendar::Calendar).to have_received(:parse).exactly(stamps.size).times
    end

    it "uses a different key for each kind of cached value",
       mutant_expression: ["ImportedCalendar", "ImportedCalendar.cipher"] do
      expect(described_class.cipher("ics-body").encrypt_and_sign("x")).not_to eq(described_class.cipher("ics-entries").encrypt_and_sign("x"))
      expect { described_class.cipher("ics-entries").decrypt_and_verify(described_class.cipher("ics-body").encrypt_and_sign("x")) }
        .to raise_error(ActiveSupport::MessageEncryptor::InvalidMessage)
    end

    it "treats a copy that decrypts but cannot be loaded (other code wrote it) like an unreadable one" do
      load_calendar
      key = ["ics-body", Digest::SHA256.hexdigest(url)]
      store.write(key, described_class.cipher("ics-body").encrypt_and_sign("sealed by other code"))
      allow(Marshal).to receive(:load).and_raise(ArgumentError, "undefined class/module Gone")
      reports = reported { described_class.body(url) }
      # the encryptor reports a failed load as an invalid message
      expect(reports.map { |error, _| error.message }.uniq).to eq(["imported calendar cache copy unreadable: ActiveSupport::MessageEncryptor::InvalidMessage"])
    end

    it "reports a feed that cannot be parsed once per body, not on every load, and not with the link" do
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return(ics(vevent("bad", "DTSTART:notadate")))
      reports = reported { 2.times { expect(load_calendar).to be_failed } }
      expect(reports.size).to eq(1)
      expect(reports.first.first.message).to eq("imported calendar could not be read: Icalendar::Values::Date::FormatError")
      expect(reports.first.last.to_s).not_to include("secret-token")
    end

    it "reports a short digest of an event uid, never the uid (it can be an email address)" do
      body = ics(vevent("someone@example.test", "DTEND:20270215T160000Z", "SUMMARY:No start"))
      reports = reported { entries_of(body) }
      expect(reports.first.last[:event_uids]).to eq([uid_digest("someone@example.test")])
      expect(reports.first.last[:event_uids].first.length).to eq(12)
      expect(reports.first.last.to_s).not_to include("someone@example.test")
    end

    it "keeps no copy of an empty body" do
      allow(IcsFetcher).to receive(:get).with(url, timeout: 10).and_return("")
      expect([load_calendar.failed?, load_calendar.fetched?]).to eq([true, false])
      expect(store.read(["ics-body", Digest::SHA256.hexdigest(url)])).to eq(:no_body)
    end

    it "reports a copy it cannot decrypt (without the link), then reads the feed again" do
      load_calendar
      store.write(["ics-body", Digest::SHA256.hexdigest(url)], "not a sealed copy")
      calendar = nil
      logged = []
      allow(Rails.logger).to receive(:error) { |message| logged << message }
      reports = reported { calendar = load_calendar }
      expect(calendar).not_to be_failed
      expect(calendar.entries.map(&:uid)).to eq(["a"])
      expect(reports.map { |error, _| error.class }).to eq([ImportedCalendar::Problem])
      expect(reports.map { |_, context| context }).to eq([{ cache: "ics-body" }])
      expect(@levels).to eq([[true, :warning]])
      expect(reports.first.first.message).to include("InvalidMessage")
      expect(logged.join).to match(/ICS cache copy unreadable: ActiveSupport::MessageEncryptor::InvalidMessage/)
      expect(logged.join).not_to include("secret-token")
    end
  end
end
