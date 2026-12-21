require 'rails_helper'

RSpec.describe CalendarHelper, type: :helper do
  include ActiveSupport::Testing::TimeHelpers

  describe "#parse_ics_calendar" do
    let(:path) { "https://calendar.example/maker.ics" }

    before do
      body = Rails.root.join("spec/support/assets/MakerRepo Test Calendar_d1ee6078f7d085e62d99150ed598526f1ead2068937d30d9b3a93b48e4b17dc0@group.calendar.google.com.ics").read
      stub_request(:get, path).to_return(status: 200, body: body)
    end

    it "returns no calendars for a blank url" do
      expect(parse_ics_calendar(nil)).to eq([])
      expect(parse_ics_calendar("")).to eq([])
    end

    it "pulls the event out of the ICS file, grouped under the md5 of the source" do
      # the fixture's only event ended 2025-11-17; events older than two months are dropped
      travel_to(Time.utc(2025, 11, 20, 12, 0)) do
        result = parse_ics_calendar(path, name: "Maker", color: "#123456")

        expect(result.size).to eq(1)
        group = result.first
        expect(group[:id]).to eq(Digest::MD5.hexdigest(path.to_s))
        expect(group[:color]).to eq("#123456")
        expect(group[:events].size).to eq(1)

        event = group[:events].first
        expect(event).to include(
          id: "2bgvhuelmj9hk3e5dvrsfrl9ba@google.com",
          groupId: group[:id],
          title: "Apples",
          allDay: true,
          display: "auto"
        )
        expect(event[:extendedProps]).to eq(name: "Maker", description: nil)
        expect(event).not_to have_key(:rrule)
        # all-day dates are calendar dates in Toronto
        expect(event[:start]).to eq("2025-11-16T00:00:00")
        expect(event[:end]).to eq("2025-11-17T00:00:00")
      end
    end

    it "drops events that ended more than two months ago" do
      travel_to(Time.utc(2026, 3, 1, 12, 0)) do
        expect(parse_ics_calendar(path).first[:events]).to eq([])
      end
    end

    it "reads no events from a URL that may not be fetched, without any request" do
      result = parse_ics_calendar("http://127.0.0.1/feed.ics")
      expect(result.first[:events]).to eq([])
      expect(a_request(:any, /./)).not_to have_been_made
    end

    it "generates a colour from the source when none is given" do
      travel_to(Time.utc(2025, 11, 20, 12, 0)) do
        color = parse_ics_calendar(path).first[:color]
        expect(color).to eq(generate_color_from_id(path.to_s))
        expect(color).to match(/\Argba\(\d+, \d+, \d+, 1\.0\)\z/)
      end
    end
  end

  describe "#parse_ics_calendar from a URL" do
    let(:url) { "https://calendar.example/feed.ics" }

    def ics(*vevents)
      (["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN"] + vevents.flatten + ["END:VCALENDAR"]).join("\r\n") + "\r\n"
    end

    def vevent(uid, lines)
      ["BEGIN:VEVENT", "UID:#{uid}", "DTSTAMP:20270101T000000Z", *lines, "END:VEVENT"]
    end

    around { |example| travel_to(Time.utc(2027, 1, 10, 12, 0)) { example.run } }

    # The [message, context] of every problem reported (Rails.error) while the block runs.
    def reported_ics_problems
      reports = []
      subscriber = Class.new { define_method(:report) { |error, handled:, severity:, context:, source:| reports << [error.message, context] } }.new
      Rails.error.subscribe(subscriber)
      begin
        yield
      ensure
        Rails.error.unsubscribe(subscriber)
      end
      reports
    end

    it "returns no calendar at all (not an empty one) when the fetch gives no body" do
      stub_request(:get, url).to_return(status: 404, body: "")
      expect(parse_ics_calendar(url)).to eq([])
    end

    it "logs and returns no events for a body with a value that is not a date" do
      stub_request(:get, url).to_return(status: 200, body: ics(vevent("bad", ["DTSTART:notadate", "SUMMARY:Bad"])))
      allow(Rails.logger).to receive(:error)
      expect(parse_ics_calendar(url).first[:events]).to eq([])
      expect(Rails.logger).to have_received(:error).with(/ICS parse error for calendar\.example\b/)
    end

    it "logs only the host of a link, never its path or query" do
      secret = "https://calendar.example/private/secret-token/feed.ics?key=abc"
      stub_request(:get, secret).to_return(status: 200, body: ics(vevent("bad", ["DTSTART:notadate", "SUMMARY:Bad"])))
      logged = []
      allow(Rails.logger).to receive(:error) { |message| logged << message }
      parse_ics_calendar(secret)
      expect(logged).not_to be_empty
      expect(logged.join).not_to match(/secret-token|key=abc|feed\.ics/)
    end

    it "reports a feed as failed when it cannot be fetched, is not a calendar, or cannot be read, but not when it is an empty calendar" do
      stub_request(:get, url).to_return(status: 404, body: "")
      expect(ics_feed(url, name: "x")).to be_failed
      stub_request(:get, url).to_return(status: 200, body: "<html>sign in</html>")
      expect(ics_feed(url, name: "x")).to be_failed
      stub_request(:get, url).to_return(status: 200, body: ics(vevent("bad", ["DTSTART:notadate"])))
      expect(ics_feed(url, name: "x")).to be_failed
      stub_request(:get, url).to_return(status: 200, body: ics)
      expect(ics_feed(url, name: "x")).not_to be_failed
      expect(ics_feed(nil, name: "x")).not_to be_failed
    end

    it "uses the given name, and groups the calendar under the md5 of its URL" do
      stub_request(:get, url).to_return(status: 200, body: ics(vevent("a", ["DTSTART:20270115T150000Z", "DTEND:20270115T160000Z", "SUMMARY:Open", "DESCRIPTION:Walk in"])))
      group = parse_ics_calendar(url, name: "Hours", color: "#abcdef").first
      expect(group).to include(id: Digest::MD5.hexdigest(url), color: "#abcdef")
      expect(group[:events].first).to include(title: "Open", allDay: false, start: "2027-01-15T10:00:00", end: "2027-01-15T11:00:00")
      expect(group[:events].first[:extendedProps]).to eq(name: "Hours", description: "Walk in")
    end

    it "drops a single event that ended more than two months ago and keeps a series that has not ended" do
      body = ics(
        vevent("old", ["DTSTART:20260801T150000Z", "DTEND:20260801T160000Z", "SUMMARY:Old"]),
        vevent("rec", ["DTSTART:20260801T150000Z", "DTEND:20260801T160000Z", "SUMMARY:Rec", "RRULE:FREQ=DAILY"])
      )
      stub_request(:get, url).to_return(status: 200, body: body)
      expect(parse_ics_calendar(url).first[:events].map { |e| e[:id] }).to eq(["rec"])
    end

    it "drops a series whose last day or last counted occurrence was more than two months ago" do
      body = ics(
        vevent("until-old", ["DTSTART:20260801T150000Z", "DTEND:20260801T160000Z", "SUMMARY:A", "RRULE:FREQ=DAILY;UNTIL=20260810T150000Z"]),
        vevent("count-old", ["DTSTART:20260801T150000Z", "DTEND:20260801T160000Z", "SUMMARY:B", "RRULE:FREQ=WEEKLY;COUNT=3"]),
        vevent("until-recent", ["DTSTART:20260801T150000Z", "DTEND:20260801T160000Z", "SUMMARY:C", "RRULE:FREQ=DAILY;UNTIL=20261220T150000Z"]),
        vevent("count-recent", ["DTSTART:20261201T150000Z", "DTEND:20261201T160000Z", "SUMMARY:D", "RRULE:FREQ=WEEKLY;COUNT=10"]),
        vevent("count-straddles", ["DTSTART:20260801T150000Z", "DTEND:20260801T160000Z", "SUMMARY:E", "RRULE:FREQ=WEEKLY;COUNT=40"]),
        vevent("count-huge", ["DTSTART:20260801T150000Z", "DTEND:20260801T160000Z", "SUMMARY:F", "RRULE:FREQ=YEARLY;COUNT=5000"]),
        vevent("weekno", ["DTSTART:20260801T150000Z", "DTEND:20260801T160000Z", "SUMMARY:G", "RRULE:FREQ=WEEKLY;BYWEEKNO=3;COUNT=2"])
      )
      stub_request(:get, url).to_return(status: 200, body: body)
      expect(parse_ics_calendar(url).first[:events].map { |e| e[:id] })
        .to eq(%w[until-recent count-recent count-straddles count-huge weekno])
    end

    it "still lists a modified instance of a series that has ended when the instance is recent" do
      body = ics(
        vevent("rec", ["DTSTART:20260801T150000Z", "DTEND:20260801T160000Z", "SUMMARY:Weekly", "RRULE:FREQ=WEEKLY;COUNT=3"]),
        vevent("rec", ["RECURRENCE-ID:20260808T150000Z", "DTSTART:20270108T170000Z", "DTEND:20270108T180000Z", "SUMMARY:Moved"])
      )
      stub_request(:get, url).to_return(status: 200, body: body)
      expect(parse_ics_calendar(url).first[:events].map { |e| e[:title] }).to eq(["Moved"])
    end

    it "turns a recurring event into an rrule string with DTSTART, the rule, the exdates and a duration in ms" do
      body = ics(vevent("rec", [
        "DTSTART:20270105T150000Z", "DTEND:20270105T163000Z", "SUMMARY:Weekly",
        "RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,TH;UNTIL=20271231T000000Z",
        "EXDATE:20270119T150000Z"
      ]))
      stub_request(:get, url).to_return(status: 200, body: body)
      event = parse_ics_calendar(url).first[:events].first
      lines = event[:rrule].split("\n")
      expect(lines.first).to eq("DTSTART:20270105T100000")
      expect(lines[1].delete_prefix("RRULE:").split(";")).to contain_exactly("FREQ=WEEKLY", "INTERVAL=2", "BYDAY=TU,TH", "UNTIL=20271230T190000")
      expect(lines.last).to eq("EXDATE:20270119T100000")
      expect(event[:duration]).to eq(90 * 60 * 1000)
    end

    it "excludes the recurrence-id dates of modified instances and lists each modified instance as its own event" do
      body = ics(
        vevent("rec", ["DTSTART:20270105T150000Z", "DTEND:20270105T160000Z", "SUMMARY:Weekly", "RRULE:FREQ=WEEKLY;BYDAY=TU;COUNT=4"]),
        vevent("rec", ["RECURRENCE-ID:20270112T150000Z", "DTSTART:20270112T170000Z", "DTEND:20270112T180000Z", "SUMMARY:Moved"]),
        vevent("rec", ["RECURRENCE-ID:20260101T150000Z", "DTSTART:20260101T170000Z", "DTEND:20260101T180000Z", "SUMMARY:Ancient"])
      )
      stub_request(:get, url).to_return(status: 200, body: body)
      events = parse_ics_calendar(url).first[:events]
      expect(events.size).to eq(2)
      main, moved = events
      expect(main[:rrule]).to include("EXDATE:20270112T100000")
      expect(moved).to include(title: "Moved", start: "2027-01-12T12:00:00", allDay: false)
      expect(moved[:id]).to eq("rec_#{Time.utc(2027, 1, 12, 15).to_i}")
    end

    it "leaves out an event that has no start, reports it, and still lists the other events" do
      body = ics(
        vevent("fine", ["DTSTART:20270115T150000Z", "DTEND:20270115T160000Z", "SUMMARY:Fine"]),
        vevent("nostart", ["DTEND:20270115T160000Z", "SUMMARY:Broken", "RRULE:FREQ=DAILY;COUNT=2"]),
        vevent("nostart-single", ["DTEND:20270115T160000Z", "SUMMARY:Broken too"])
      )
      stub_request(:get, url).to_return(status: 200, body: body)
      events = nil
      reports = reported_ics_problems { events = parse_ics_calendar(url).first[:events] }
      expect(events.map { |e| e[:id] }).to eq(["fine"])
      expect(reports.size).to eq(1)
      expect(reports.first.last).to include(kinds: { "ICS event has no usable start" => 2 }, event_uids: %w[nostart nostart-single].map { |uid| Digest::SHA256.hexdigest(uid)[0, 12] },
                                            calendar: Digest::MD5.hexdigest(url))
    end

    # FullCalendar reads an end at the start as no end.
    it "gives a recurring event without an end its start as end time and no duration" do
      body = ics(vevent("noend", ["DTSTART:20270115T150000Z", "SUMMARY:Open ended", "RRULE:FREQ=DAILY;COUNT=2"]))
      stub_request(:get, url).to_return(status: 200, body: body)
      event = parse_ics_calendar(url).first[:events].first
      expect(event[:end]).to eq("2027-01-15T10:00:00")
      expect(event[:start]).to eq("2027-01-15T10:00:00")
      expect(event).not_to have_key(:duration)
      expect(event[:rrule]).to start_with("DTSTART:20270115T100000")
    end

    it "keeps single events and modified instances without an end (an all-day one lasts its day), judging their age by the start" do
      body = ics(
        vevent("day", ["DTSTART;VALUE=DATE:20270112", "SUMMARY:All day"]),
        vevent("old", ["DTSTART:20260801T150000Z", "SUMMARY:Old"]),
        vevent("rec", ["DTSTART:20270105T150000Z", "DTEND:20270105T160000Z", "SUMMARY:Weekly", "RRULE:FREQ=WEEKLY;COUNT=4"]),
        vevent("rec", ["RECURRENCE-ID:20270112T150000Z", "DTSTART:20270112T170000Z", "SUMMARY:Moved"]),
        vevent("rec", ["RECURRENCE-ID:20260101T150000Z", "DTSTART:20260101T170000Z", "SUMMARY:Ancient"])
      )
      stub_request(:get, url).to_return(status: 200, body: body)
      events = parse_ics_calendar(url).first[:events]
      expect(events.map { |e| e[:title] }).to match_array(["All day", "Weekly", "Moved"])
      expect(events.find { |e| e[:title] == "All day" }).to include(allDay: true, start: "2027-01-12T00:00:00", end: "2027-01-13T00:00:00")
    end

    it "lists a modified instance whose master event is not in the feed" do
      body = ics(vevent("orphan", ["RECURRENCE-ID;VALUE=DATE:20270112", "DTSTART;VALUE=DATE:20270112", "DTEND;VALUE=DATE:20270113", "SUMMARY:Alone"]))
      stub_request(:get, url).to_return(status: 200, body: body)
      events = parse_ics_calendar(url).first[:events]
      expect(events.map { |e| [e[:title], e[:allDay]] }).to eq([["Alone", true]])
    end

    it "leaves out a modified instance that has no start of its own, and reports it" do
      body = ics(
        vevent("rec", ["DTSTART:20270105T150000Z", "DTEND:20270105T160000Z", "SUMMARY:Weekly", "RRULE:FREQ=WEEKLY;COUNT=4"]),
        vevent("rec", ["RECURRENCE-ID:20270112T150000Z", "DTEND:20270112T180000Z", "SUMMARY:No start"])
      )
      stub_request(:get, url).to_return(status: 200, body: body)
      events = nil
      reports = reported_ics_problems { events = parse_ics_calendar(url).first[:events] }
      expect(events.map { |e| e[:title] }).to eq(["Weekly"])
      expect(reports.map { |_, context| [context[:kinds], context[:event_uids]] }).to eq([[{ "ICS event has no usable start" => 1 }, [Digest::SHA256.hexdigest("rec")[0, 12]]]])
    end

    ["FREQ=WEEKLY;BYDAY=MO,TU,TH;COUNT=6", "FREQ=MONTHLY;BYDAY=1MO,-1FR;COUNT=6"].each do |rule|
      it "lists #{rule} without reporting its weekday list" do
        body = ics(vevent("days", ["DTSTART:20261201T150000Z", "DTEND:20261201T160000Z", "SUMMARY:Days", "RRULE:#{rule}"]))
        stub_request(:get, url).to_return(status: 200, body: body)
        events = nil
        reports = reported_ics_problems { events = parse_ics_calendar(url).first[:events] }
        expect(reports).to eq([])
        expect(events.map { |e| e[:id] }).to eq(["days"])
        expect(events.first[:rrule]).to include("BYDAY=#{rule[/BYDAY=([^;]+)/, 1]}")
      end
    end
  end

  describe "#parse_ics_calendar with all-day events" do
    let(:url) { "https://calendar.example/all-day.ics" }

    def ics(*vevents)
      (["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN"] + vevents.flatten + ["END:VCALENDAR"]).join("\r\n") + "\r\n"
    end

    def vevent(uid, lines)
      ["BEGIN:VEVENT", "UID:#{uid}", "DTSTAMP:20260101T000000Z", *lines, "END:VEVENT"]
    end

    def events_for(body, now: Time.utc(2026, 10, 28, 16, 0))
      stub_request(:get, url).to_return(status: 200, body: body)
      travel_to(now) { parse_ics_calendar(url).first[:events] }
    end

    def in_process_zone(zone)
      original = ENV["TZ"]
      ENV["TZ"] = zone
      yield
    ensure
      ENV["TZ"] = original
    end

    %w[UTC America/Toronto America/Vancouver].each do |zone|
      context "when the process zone is #{zone}" do
        around { |example| in_process_zone(zone) { example.run } }

        it "keeps a single all-day date on that date, with the exclusive end on the next date" do
          events = events_for(ics(vevent("one", ["DTSTART;VALUE=DATE:20261030", "DTEND;VALUE=DATE:20261031", "SUMMARY:Closed"])))
          expect(events.first).to include(allDay: true, start: "2026-10-30T00:00:00", end: "2026-10-31T00:00:00")
        end

        it "keeps a multi-day all-day span on its dates, ending on the exclusive end date" do
          events = events_for(ics(vevent("span", ["DTSTART;VALUE=DATE:20261030", "DTEND;VALUE=DATE:20261102", "SUMMARY:Break"])))
          expect(events.first).to include(allDay: true, start: "2026-10-30T00:00:00", end: "2026-11-02T00:00:00")
        end

        it "keeps all-day dates on the days clocks change" do
          body = ics(
            vevent("spring", ["DTSTART;VALUE=DATE:20260308", "DTEND;VALUE=DATE:20260309", "SUMMARY:Spring"]),
            vevent("fall", ["DTSTART;VALUE=DATE:20261101", "DTEND;VALUE=DATE:20261102", "SUMMARY:Fall"])
          )
          events = events_for(body, now: Time.utc(2026, 3, 1, 12, 0)).index_by { |e| e[:title].to_s }
          expect(events["Spring"]).to include(start: "2026-03-08T00:00:00", end: "2026-03-09T00:00:00")
          fall = events_for(body, now: Time.utc(2026, 10, 28, 12, 0)).index_by { |e| e[:title].to_s }["Fall"]
          expect(fall).to include(start: "2026-11-01T00:00:00", end: "2026-11-02T00:00:00")
        end

        it "keeps the dates of a recurring all-day series, its exceptions and its end" do
          body = ics(vevent("series", ["DTSTART;VALUE=DATE:20261030", "DTEND;VALUE=DATE:20261031", "SUMMARY:Weekly",
                                       "RRULE:FREQ=WEEKLY;UNTIL=20261231", "EXDATE;VALUE=DATE:20261106"]))
          event = events_for(body).first
          expect(event[:start]).to eq("2026-10-30T00:00:00")
          expect(event[:rrule]).to eq("DTSTART:20261030T000000\nRRULE:FREQ=WEEKLY;UNTIL=20261231T235959\nEXDATE:20261106T000000")
        end

        it "reads a floating time as Toronto wall-clock time" do
          body = ics(vevent("floating", ["DTSTART:20261030T090000", "DTEND:20261030T100000", "SUMMARY:Open"]))
          expect(events_for(body).first).to include(allDay: false, start: "2026-10-30T09:00:00", end: "2026-10-30T10:00:00")
        end

        it "reads floating times on the days clocks change as Toronto wall-clock time" do
          spring = ics(vevent("spring", ["DTSTART:20260308T090000", "DTEND:20260308T170000", "SUMMARY:Spring"]))
          expect(events_for(spring, now: Time.utc(2026, 3, 1, 12, 0)).first).to include(start: "2026-03-08T09:00:00", end: "2026-03-08T17:00:00")
          fall = ics(vevent("fall", ["DTSTART:20261101T090000", "DTEND:20261101T170000", "SUMMARY:Fall"]))
          expect(events_for(fall).first).to include(start: "2026-11-01T09:00:00", end: "2026-11-01T17:00:00")
        end

        it "keeps a floating recurring series, its exceptions and its end in Toronto wall-clock time" do
          body = ics(vevent("series", ["DTSTART:20261030T090000", "DTEND:20261030T100000", "SUMMARY:Weekly",
                                       "RRULE:FREQ=WEEKLY;UNTIL=20261231T235959", "EXDATE:20261106T090000"]))
          event = events_for(body).first
          expect(event[:start]).to eq("2026-10-30T09:00:00")
          expect(event[:rrule]).to eq("DTSTART:20261030T090000\nRRULE:FREQ=WEEKLY;UNTIL=20261231T235959\nEXDATE:20261106T090000")
          expect(event[:duration]).to eq(3_600_000)
        end

        it "leaves timed events on their own instant" do
          body = ics(vevent("timed", ["DTSTART:20261030T150000Z", "DTEND:20261030T160000Z", "SUMMARY:Open"]))
          expect(events_for(body).first).to include(allDay: false, start: "2026-10-30T11:00:00", end: "2026-10-30T12:00:00")
        end
      end
    end
  end

  describe "#generate_color_from_id" do
    it "gives the same colour for the same id, as rgba with the given opacity" do
      expect(generate_color_from_id("abc", 0.5)).to eq(generate_color_from_id("abc", 0.5))
      expect(generate_color_from_id("abc", 0.5)).to match(/\Argba\(\d+, \d+, \d+, 0\.5\)\z/)
    end

    it "reads a numeric id as the number and a text id from its bytes" do
      expect(generate_color_from_id("7")).to eq(generate_color_from_id(7))
      expect(generate_color_from_id("0")).to match(/\Argba/)
      expect(generate_color_from_id("7x")).to eq(generate_color_from_id("7"))
      expect(generate_color_from_id("abc")).not_to eq(generate_color_from_id("abd"))
    end

    # Ids 1, 3, 4, 6, 8, 9, 11, 50 and -7 start lighter than 3:1 and are darkened by the contrast loop; the others are not.
    pinned_colors = {
      0 => "rgba(230, 25, 25, 1.0)", 1 => "rgba(17, 166, 61, 1.0)", 2 => "rgba(149, 32, 233, 1.0)",
      3 => "rgba(154, 137, 14, 1.0)", 4 => "rgba(16, 155, 183, 1.0)", 5 => "rgba(238, 43, 148, 1.0)",
      6 => "rgba(52, 171, 13, 1.0)", 7 => "rgba(58, 50, 241, 1.0)", 8 => "rgba(241, 100, 30, 1.0)",
      9 => "rgba(10, 164, 106, 1.0)", 10 => "rgba(223, 13, 242, 1.0)", 11 => "rgba(121, 151, 7, 1.0)",
      12 => "rgba(20, 133, 245, 1.0)", 13 => "rgba(247, 24, 70, 1.0)", 50 => "rgba(189, 116, 15, 1.0)",
      99 => "rgba(220, 57, 243, 1.0)", 100 => "rgba(122, 145, 8, 1.0)", 1000 => "rgba(242, 13, 89, 1.0)",
      123_456_789 => "rgba(81, 57, 243, 1.0)", 10**15 => "rgba(8, 145, 99, 1.0)",
      -1 => "rgba(52, 110, 249, 1.0)", -7 => "rgba(16, 158, 10, 1.0)", -250 => "rgba(13, 152, 165, 1.0)",
      "abc" => "rgba(242, 33, 190, 1.0)", "abd" => "rgba(71, 145, 8, 1.0)", "" => "rgba(230, 25, 25, 1.0)",
      "007" => "rgba(58, 50, 241, 1.0)", "https://calendar.example/maker.ics" => "rgba(238, 43, 95, 1.0)"
    }

    pinned_colors.each do |id, color|
      it "gives #{id.inspect} exactly #{color}" do
        expect(generate_color_from_id(id)).to eq(color)
      end
    end

    it "puts the opacity last without changing the colour" do
      expect(generate_color_from_id(5, 0.5)).to eq("rgba(238, 43, 148, 0.5)")
    end

    it "never goes lighter than a 3:1 contrast against white, across all six hue sectors" do
      colors = (1..200).map { |i| generate_color_from_id(i) }
      colors.each do |c|
        r, g, b = c.scan(/\d+/).first(3).map(&:to_i)
        expect(contrast_with_white(r, g, b)).to be >= 3.0
      end
      expect(colors.uniq.size).to be > 100
    end
  end

  describe "#contrast_with_white" do
    it "is 1 for white and 21 for black, using both luminance branches" do
      expect(contrast_with_white(255, 255, 255)).to be_within(0.001).of(1.0)
      expect(contrast_with_white(0, 0, 0)).to be_within(0.001).of(21.0)
      expect(contrast_with_white(5, 5, 5)).to be > 15
    end
  end

  describe "#calendar_texts_data" do
    def texts(locale)
      JSON.parse(I18n.with_locale(locale) { calendar_texts_data }.fetch(:calendar_texts))
    end

    it "gives the calendar its words in English, keyed by the names the script reads" do
      english = texts(:en)

      expect(english["hints"]).to eq("closeHint" => "Close", "timeHint" => "Time", "eventHint" => "Event", "navLinkHint" => "Go to $0")
      expect(english["daysButtonHints"]).to eq("prev" => "Previous days", "next" => "Next days")
      expect(english["publishDrafts"]).to eq("timeGridWeek" => "Publish This Week's Drafts", "dayGridMonth" => "Publish This Month's Drafts")
      expect(english).to include("showMyShiftsOnly" => "Show My Shifts Only", "hours" => "{hours} hrs", "book" => "Book")
    end

    it "gives them in French on a French page, with the same names" do
      french = texts(:fr)

      expect(french.keys).to match_array(texts(:en).keys)
      expect(french["hints"]).to include("closeHint" => "Fermer", "navLinkHint" => "Aller au $0")
      expect(french).to include("showMyShiftsOnly" => "Afficher seulement mes quarts", "book" => "Réserver")
    end
  end
end
