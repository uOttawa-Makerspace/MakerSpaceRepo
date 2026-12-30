# frozen_string_literal: true

require "rails_helper"

RSpec.describe RecurrenceRule do
  let(:weekly) { "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO\nEXDATE:20270308T150000Z" }
  let(:series_start) { Time.utc(2027, 3, 1, 15) }

  def rule(text = weekly) = described_class.new(text, series_start)

  it "reads a rule with leading spaces and CRLF line ends, and one with no lines" do
    expect(rule("  DTSTART:20270505T130000Z\r\n  RRULE:FREQ=DAILY\r\n").without_occurrence(Time.utc(2027, 5, 6, 13)))
      .to eq("DTSTART;TZID=America/Toronto:20270505T090000\nRRULE:FREQ=DAILY\nEXDATE:20270506T130000Z")
    expect(rule(nil).with_time_from(weekly, at: series_start)).to eq(weekly)
  end

  describe ".lines" do
    it "strips each line and drops the blank ones, whatever the line ends" do
      expect(described_class.lines("  RRULE:FREQ=DAILY;COUNT=2  \r\n\n   \nEXDATE:20270308T150000Z\n"))
        .to eq(["RRULE:FREQ=DAILY;COUNT=2", "EXDATE:20270308T150000Z"])
      expect(described_class.lines("A B\nC D")).to eq(["A B", "C D"])
      expect(described_class.lines(nil)).to eq([])
    end
  end

  describe ".rule_body" do
    it "is the RRULE line without its prefix and surrounding spaces, or the bare value" do
      stored = "DTSTART:20270301T150000Z\nRRULE:  FREQ=DAILY;COUNT=3  \nEXDATE:20270308T150000Z"
      expect(described_class.rule_body(stored)).to eq("FREQ=DAILY;COUNT=3")
      expect(described_class.rule_body("FREQ=DAILY;COUNT=3 ")).to eq("FREQ=DAILY;COUNT=3")
      expect(described_class.rule_body("RRULE:RRULE:FREQ=DAILY")).to eq("FREQ=DAILY")
      expect(described_class.rule_body("")).to eq("")
    end
  end

  describe ".start_of", mutant_expression: ["RecurrenceRule.start_of", "RecurrenceRule.parse_start"] do
    def start(line) = described_class.start_of(line)

    it "is the instant of a UTC stamp" do
      expect(start("DTSTART:20270310T150000Z")).to eq(Time.utc(2027, 3, 10, 15))
      expect(start("DTSTART;TZID=Europe/Paris:20270310T150000Z")).to eq(Time.utc(2027, 3, 10, 15))
    end

    it "reads a stamp without Z as Toronto time, on both sides of the spring clock change, whatever the app's zone" do
      Time.use_zone("Europe/Paris") do
        expect(start("DTSTART:20270313T100000")).to eq(Time.utc(2027, 3, 13, 15))
        expect(start("DTSTART:20270315T100000")).to eq(Time.utc(2027, 3, 15, 14))
        expect(start("DTSTART;TZID=:20270315T100000")).to eq(Time.utc(2027, 3, 15, 14))
      end
    end

    it "reads a stamp in the zone the line names" do
      expect(start("DTSTART;TZID=Europe/Paris:20270315T100000")).to eq(Time.utc(2027, 3, 15, 9))
      expect(start("DTSTART;TZID=America/Vancouver:20270315T100000")).to eq(Time.utc(2027, 3, 15, 17))
    end

    it "is nil for a line with no stamp" do
      expect(start("DTSTART:")).to be_nil
      expect(start("DTSTART")).to be_nil
      expect(start("DTSTART:   ")).to be_nil
      expect(start("DTSTART;TZID=America/Toronto")).to be_nil
    end

    it "is nil for anything but a whole stamp: a date, eight digits, T and six, with or without Z" do
      ["20270315T100000:extra", "20270315T100000 extra", "20270315T100000Zx", "x20270315T100000", " 20270315T100000",
       "20270315T1000", "20270315", "20270315Z", "2027-03-15T10:00:00", "20270315T100000\nx"].each do |stamp|
        expect(start("DTSTART:#{stamp}")).to be_nil, stamp.inspect
      end
    end

    it "is nil for a stamp or zone it cannot read" do
      expect(start("DTSTART;TZID=Nowhere/Land:20270315T100000")).to be_nil
      expect(start("DTSTART:garbage")).to be_nil
      expect(start("DTSTART:20271345T250000Z")).to be_nil
      expect(start("DTSTART:20271345T100000")).to be_nil
    end
  end

  describe ".readable_start?", mutant_expression: ["RecurrenceRule.readable_start?", "RecurrenceRule.parse_start"] do
    it "is true for a start it can read, and for a line with no stamp" do
      expect(described_class.readable_start?("DTSTART:20270310T150000Z")).to be(true)
      expect(described_class.readable_start?("DTSTART;TZID=America/Toronto:20270310T100000")).to be(true)
      expect(described_class.readable_start?("DTSTART:")).to be(true)
    end

    it "is false for a stamp or zone it cannot read" do
      expect(described_class.readable_start?("DTSTART:garbage")).to be(false)
      expect(described_class.readable_start?("DTSTART:20270310T100000:extra")).to be(false)
      expect(described_class.readable_start?("DTSTART;TZID=Nowhere/Land:20270310T100000")).to be(false)
    end
  end

  describe ".exdate_instants" do
    def instants(rule) = described_class.exdate_instants(rule)
    def at(*) = Time.utc(*).to_i

    it "is the instant of every value of every EXDATE line, and of no other line" do
      rule = "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;UNTIL=20271201T000000Z\n" \
             "EXDATE:20270308T150000Z, 20270315T140000Z\n  EXDATE:20270322T140000Z\n"
      expect(instants(rule)).to eq(Set[at(2027, 3, 8, 15), at(2027, 3, 15, 14), at(2027, 3, 22, 14)])
    end

    it "reads a value without Z as Toronto time on both sides of the spring clock change, whatever the app's zone" do
      Time.use_zone("Europe/Paris") do
        expect(instants("EXDATE:20270308T100000,20270315T100000")).to eq(Set[at(2027, 3, 8, 15), at(2027, 3, 15, 14)])
      end
    end

    it "reads a value in the zone the line names, and in Toronto when it names one that does not exist" do
      expect(instants("EXDATE;TZID=Europe/Paris:20270315T100000")).to eq(Set[at(2027, 3, 15, 9)])
      expect(instants("EXDATE;TZID=Europe/Paris;VALUE=DATE-TIME:20270315T100000")).to eq(Set[at(2027, 3, 15, 9)])
      expect(instants("EXDATE;TZID=Nowhere/Land:20270315T100000")).to eq(Set[at(2027, 3, 15, 14)])
    end

    it "reads a plain date as that day's midnight in the zone" do
      expect(instants("EXDATE;VALUE=DATE:20270315")).to eq(Set[at(2027, 3, 15, 4)])
    end

    it "skips a value that is not a stamp, and has nothing for a rule without exclusions" do
      expect(instants("EXDATE:soon,,20270315,x20270316T100000Z,20270317T100000Zx")).to eq(Set[at(2027, 3, 15, 4)])
      expect(instants("EXDATE:20270315T100000Z:junk")).to eq(Set[])
      expect(instants("EXDATE")).to eq(Set[])
      expect(instants("RRULE:FREQ=DAILY")).to eq(Set[])
      expect(instants(nil)).to eq(Set[])
    end
  end

  describe "reading the start" do
    def start_line(text) = rule(text).without_occurrence(Time.utc(2030, 1, 1)).lines.first.chomp

    it "reads a UTC start, a Toronto start and a start with no zone (Toronto) as the same instant" do
      expected = "DTSTART;TZID=America/Toronto:20270310T100000"
      expect(start_line("DTSTART:20270310T150000Z\nRRULE:FREQ=DAILY")).to eq(expected)
      expect(start_line("DTSTART;TZID=America/Toronto:20270310T100000\nRRULE:FREQ=DAILY")).to eq(expected)
      expect(start_line("DTSTART:20270310T100000\nRRULE:FREQ=DAILY")).to eq(expected)
    end

    it "reads a start in another named zone in that zone" do
      expect(start_line("DTSTART;TZID=Europe/Paris:20270310T160000\nRRULE:FREQ=DAILY")).to eq("DTSTART;TZID=America/Toronto:20270310T100000")
    end

    it "takes the series start for a rule with no start or an empty one" do
      # the series start is 2027-03-01 15:00Z, 10:00 in Toronto
      expect(start_line("RRULE:FREQ=DAILY")).to eq("DTSTART;TZID=America/Toronto:20270301T100000")
      expect(start_line("DTSTART:\nRRULE:FREQ=DAILY")).to eq("DTSTART;TZID=America/Toronto:20270301T100000")
    end
  end

  describe "with the app in another zone" do
    around { |example| Time.use_zone("Europe/Paris") { example.run } }

    it "writes the start in Toronto time under the Toronto zone name" do
      expect(rule("DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO").without_occurrence(Time.utc(2027, 3, 15, 14)))
        .to eq("DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO\nEXDATE:20270315T140000Z")
    end

    it "takes the start of the DTSTART line wherever it is, and keeps a line it does not know" do
      text = "X-NOTE:kept\nDTSTART:20270302T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=TU"
      expect(rule(text).without_occurrence(Time.utc(2027, 3, 16, 14))).to eq(
        "DTSTART;TZID=America/Toronto:20270302T100000\nRRULE:FREQ=WEEKLY;BYDAY=TU\nEXDATE:20270316T140000Z\nX-NOTE:kept"
      )
    end
  end

  it "edits a rule stored with a Toronto start from the same start as one with a UTC start" do
    toronto = "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO\nEXDATE:20270308T150000Z"
    expect(rule(toronto).without_occurrence(Time.utc(2027, 3, 15, 14))).to eq(rule.without_occurrence(Time.utc(2027, 3, 15, 14)))
    expect(rule(toronto).ending_before(Time.utc(2027, 3, 15, 14))).to eq(rule.ending_before(Time.utc(2027, 3, 15, 14)))
  end

  # Times arrive as UTC from the controllers, but a zoned time gives the same stamps.
  describe "with a time in another zone" do
    let(:toronto) { Time.utc(2027, 3, 15, 15).in_time_zone("America/Toronto") }

    it "writes its UTC stamp" do
      expect(rule.without_occurrence(toronto)).to include("EXDATE:20270315T150000Z")
      expect(rule.ending_before(toronto)).to include("UNTIL=20270315T035959Z")
      expect(rule.appending_exdate(toronto)).to end_with("EXDATE:20270315T150000Z")
      expect(rule.appending_exdate(Time.new(2027, 3, 15, 16, 0, 0, "+01:00"))).to end_with("EXDATE:20270315T150000Z")
    end
  end

  describe "#dialog_fields" do
    # The dialog has a box for each plain weekday only.
    it "gives no weekday for one that has an ordinal" do
      expect(rule("RRULE:FREQ=MONTHLY;BYDAY=1MO,-1FR").dialog_fields[:weekdays]).to eq([])
      expect(rule("RRULE:FREQ=WEEKLY;BYDAY=MO,2TU").dialog_fields[:weekdays]).to eq(["MO"])
    end

    it "is the frequency, the weekdays and the Toronto date of the last day" do
      expect(rule("DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;UNTIL=20270316T035959Z;BYDAY=MO,WE").dialog_fields)
        .to eq(frequency: "WEEKLY", weekdays: %w[MO WE], until: "2027-03-15")
    end

    JSON.parse(Rails.root.join("spec/fixtures/calendar_dst_cases.json").read)["untilDates"].each do |c|
      it "is the Toronto date of a series written to end on #{c['label']}" do
        expect(rule("RRULE:FREQ=DAILY;UNTIL=#{c['until']}").dialog_fields[:until]).to eq(c["date"])
      end
    end

    it "reads a bare rule body, a date-only or wall-clock UNTIL, and none" do
      expect(rule("FREQ=DAILY;UNTIL=20270320").dialog_fields).to eq(frequency: "DAILY", weekdays: [], until: "2027-03-20")
      expect(rule("RRULE:FREQ=MONTHLY;UNTIL=20270320T235959").dialog_fields).to eq(frequency: "MONTHLY", weekdays: [], until: "2027-03-20")
      expect(rule.dialog_fields).to eq(frequency: "WEEKLY", weekdays: ["MO"], until: nil)
    end
  end

  describe "#without_occurrence" do
    it "does not cut a rule that cannot be expanded" do
      ["FREQ=DAILY;UNTIL=20271399", "FREQ=DAILY;UNTIL=garbage", "FREQ=DAILY;COUNT=", "FREQ=DAILY;BYDAY"].each do |body|
        expect { rule("RRULE:#{body}").without_occurrence(Time.utc(2027, 3, 15, 15)) }
          .to raise_error(RecurringSeries::UnsupportedRule), body
      end
    end

    it "needs no series start for a rule that has its own" do
      expect(described_class.new("DTSTART:20270301T150000Z\nRRULE:FREQ=DAILY", nil).without_occurrence(Time.utc(2027, 3, 2, 15)))
        .to eq("DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=DAILY\nEXDATE:20270302T150000Z")
    end

    it "writes the excluded instant of a zoned time as its UTC stamp" do
      paris = Time.utc(2027, 3, 15, 14).in_time_zone("Europe/Paris")
      expect(rule.without_occurrence(paris)).to include("\nEXDATE:20270315T140000Z\n")
    end

    it "excludes the instant and keeps the earlier exclusions" do
      expect(rule.without_occurrence(Time.utc(2027, 3, 15, 15))).to eq(
        "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO\nEXDATE:20270315T150000Z\nEXDATE:20270308T150000Z"
      )
    end

    it "starts a rule stored without a DTSTART at the series start" do
      expect(rule("RRULE:FREQ=DAILY").without_occurrence(Time.utc(2027, 3, 2, 15))).to eq(
        "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=DAILY\nEXDATE:20270302T150000Z"
      )
    end
  end

  describe "#ending_before" do
    let(:cut) { Time.utc(2027, 3, 5, 15) }

    def ended(body) = rule("DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:#{body}").ending_before(cut)

    # The days of March the cut series still has, after the validator has accepted it.
    def days_left(text)
      expect(RecurrenceRuleValidator.error_for(text, series_start)).to be_nil, text
      window = series_start..(series_start + 1.year)
      march(text).occurrences_starting_in(window, limit: 20).occurrences.map { |occurrence| occurrence.starts_at.day }
    end

    def march(text)
      starts_at = series_start.in_time_zone("America/Toronto")
      RecurringSeries.new(rule: text, starts_at: starts_at, ends_at: starts_at + 1.hour)
    end

    ["FREQ=DAILY;UNTIL=20270401", "FREQ=DAILY;UNTIL=20270401T235959", "FREQ=DAILY;UNTIL=20270401T235959Z",
     "FREQ=DAILY;UNTIL=20270401t235959z", "UNTIL=20270401T235959Z;FREQ=DAILY", "UNTIL=20270401;FREQ=DAILY",
     "FREQ=DAILY; UNTIL =20270401", "FREQ=DAILY;"].each do |body|
      it "leaves the new end as the only one of #{body.inspect}" do
        text = ended(body)
        expect(text).to eq("DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=DAILY;UNTIL=20270305T045959Z")
        expect(days_left(text)).to eq([1, 2, 3, 4])
      end
    end

    it "takes the place of a count that runs past the cut: a rule holds one of the two" do
      expect(ended("FREQ=DAILY;COUNT=10")).to end_with("\nRRULE:FREQ=DAILY;UNTIL=20270305T045959Z")
      expect(days_left(ended("FREQ=DAILY;COUNT=10"))).to eq([1, 2, 3, 4])
    end

    # A second tab still showing the series before an earlier cut can ask for a later one.
    ["FREQ=DAILY;COUNT=2", "FREQ=DAILY;COUNT=4", "FREQ=DAILY;UNTIL=20270303", "FREQ=DAILY;UNTIL=20270304T235959",
     "FREQ=DAILY;UNTIL=20270305T045959Z", "FREQ=DAILY;COUNT=10;UNTIL=20270302T150000Z"].each do |body|
      it "leaves #{body.inspect}, which has ended before the cut, as it is written" do
        text = "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:#{body}"
        expect(rule(text).ending_before(cut)).to eq(text)
      end
    end

    # A tab from before an earlier change can send a later time of day than the series now has.
    it "removes the occurrence of the chosen day when it is earlier than the time that was sent" do
      text = "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=DAILY;UNTIL=20270306T045959Z"
      cut_text = rule(text).ending_before(Time.utc(2027, 3, 5, 19))

      expect(cut_text).to end_with("\nRRULE:FREQ=DAILY;UNTIL=20270305T045959Z")
      expect(days_left(cut_text)).to eq([1, 2, 3, 4])
    end

    it "cuts a series whose last occurrence is the one it starts from" do
      ["FREQ=DAILY;COUNT=5", "FREQ=DAILY;UNTIL=20270305", "FREQ=DAILY;UNTIL=20270305T150000Z"].each do |body|
        expect(days_left(ended(body))).to eq([1, 2, 3, 4])
      end
    end

    it "cuts a series whose later occurrences are all excluded" do
      text = "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=DAILY;COUNT=5\nEXDATE:20270305T150000Z"
      expect(rule(text).ending_before(cut)).to include("\nRRULE:FREQ=DAILY;UNTIL=20270305T045959Z\n")
    end

    it "replaces an end that cannot be read" do
      expect(ended("FREQ=DAILY;UNTIL=garbage")).to end_with("\nRRULE:FREQ=DAILY;UNTIL=20270305T045959Z")
    end

    it "replaces each earlier UTC end that follows another part" do
      text = "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;UNTIL=20271201T000000Z;BYDAY=MO;UNTIL=20271202T000000Z"
      expect(rule(text).ending_before(Time.utc(2027, 3, 15, 14).in_time_zone("Europe/Paris"))).to eq(
        "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270315T035959Z"
      )
    end

    it "ends the series with the Toronto day before the instant, replacing a later end" do
      expect(rule("DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20271201T000000Z")
               .ending_before(Time.utc(2027, 3, 15, 15))).to eq(
                 "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270315T035959Z"
               )
    end

    it "counts days, and reads a wall-clock end, in Toronto whatever zone the app is in" do
      Time.use_zone("Asia/Tokyo") do
        expect(ended("FREQ=DAILY;UNTIL=20270305T120000"))
          .to eq("DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=DAILY;UNTIL=20270305T045959Z")
      end
    end

    # Daily and weekly are the finest repeats a rule may have, so there is at most one occurrence a day.
    describe "around the clock changes" do
      let(:zone) { ActiveSupport::TimeZone["America/Toronto"] }

      def times(text, first)
        series = RecurringSeries.new(rule: text, starts_at: first, ends_at: first + 1.hour)
        series.occurrences_starting_in(first..(first + 1.month), limit: 40).occurrences.map(&:starts_at)
      end

      { "forward" => [2027, 3, 14], "back" => [2027, 11, 7] }.each do |change, (year, month, day)|
        [["FREQ=DAILY", 1], ["FREQ=WEEKLY;BYDAY=SU", 7]].each do |body, step|
          (-1..1).each do |offset|
            it "keeps every occurrence before the cut #{offset} steps from the clocks going #{change}, #{body}" do
              first = zone.local(year, month, day, 10) - (2 * step).days
              start = zone.local(year, month, day, 10) + (offset * step).days
              text = "DTSTART;TZID=America/Toronto:#{first.strftime('%Y%m%dT%H%M%S')}\nRRULE:#{body}"
              kept = times(text, first).select { |time| time < start }

              expect(times(described_class.new(text, first).ending_before(start), first)).to eq(kept)
              expect(kept.size).to eq(2 + offset)
            end
          end
        end
      end
    end
  end

  describe "#appending_exdate" do
    it "writes the UTC stamp of a zoned time" do
      paris = Time.utc(2027, 3, 22, 15).in_time_zone("Europe/Paris")
      expect(rule.appending_exdate(paris)).to end_with("\nEXDATE:20270322T150000Z")
    end

    it "adds the instant as one more exclusion and leaves the rest as written" do
      expect(rule.appending_exdate(Time.utc(2027, 3, 22, 15))).to eq("#{weekly}\nEXDATE:20270322T150000Z")
    end

    it "returns the rule untouched when the rule or the instant is blank" do
      expect(rule.appending_exdate(nil)).to eq(weekly)
      expect(rule(nil).appending_exdate(Time.utc(2027, 3, 22, 15))).to be_nil
      expect(rule("").appending_exdate(Time.utc(2027, 3, 22, 15))).to eq("")
    end
  end

  describe "#moved_to",
           mutant_expression: ["RecurrenceRule#moved_to", "RecurrenceRule#at_time_of",
                               "RecurrenceRule#through_end_date"] do
    let(:eleven) { Time.utc(2027, 4, 5, 15) }
    let(:start_line) { "DTSTART;TZID=America/Toronto:20270405T100000" }

    def moved(text) = described_class.new(text, Time.utc(2027, 4, 5, 14)).moved_to(eleven)

    def rrule_after(rrule) = moved("#{start_line}\nRRULE:#{rrule}").lines(chomp: true).last

    it "moves the start and each exclusion to the new clock time" do
      stored = "#{start_line}\nRRULE:FREQ=WEEKLY;BYDAY=MO\nEXDATE:20270412T140000Z,20270419T140000Z"

      expect(moved(stored)).to eq("DTSTART;TZID=America/Toronto:20270405T110000\nRRULE:FREQ=WEEKLY;BYDAY=MO\n" \
                                  "EXDATE:20270412T150000Z\nEXDATE:20270419T150000Z")
    end

    it "writes no line beyond the rule when nothing is excluded, an exclusion line with no value too" do
      ["", "\nEXDATE:"].each do |exclusions|
        expect(moved("RRULE:FREQ=DAILY#{exclusions}")).to eq("RRULE:FREQ=DAILY")
      end
    end

    it "adds no start line to a rule stored without one" do
      expect(moved("RRULE:FREQ=DAILY\nEXDATE:20270412T140000Z")).to eq("RRULE:FREQ=DAILY\nEXDATE:20270412T150000Z")
    end

    it "leaves a text with no rule line as it is" do
      ["", "FREQ=DAILY", "EXDATE:20270412T140000Z"].each { |text| expect(moved(text)).to eq(text) }
      expect(moved(nil)).to be_nil
    end

    %w[20270419 20270419T140000Z 20270419T100000].each do |stored_end|
      it "writes the end #{stored_end} as the last second of its date in Toronto" do
        Time.use_zone("Asia/Tokyo") do
          expect(rrule_after("FREQ=DAILY;UNTIL=#{stored_end};INTERVAL=2"))
            .to eq("RRULE:FREQ=DAILY;UNTIL=20270420T035959Z;INTERVAL=2")
        end
      end
    end

    it "leaves an end that is no date, and a rule with no end, as they are" do
      ["FREQ=DAILY;UNTIL=20271399T000000Z", "FREQ=DAILY;UNTIL=T", "FREQ=DAILY;COUNT=3"].each do |rrule|
        expect(rrule_after(rrule)).to eq("RRULE:#{rrule}")
      end
    end
  end

  describe "#with_time_from" do
    it "takes the Toronto time of day of the new start, to the second, whatever the app's zone" do
      # 17:45:30Z on 2027-03-22 is 13:45:30 daylight time; the series starts on 2027-03-01, in standard time
      Time.use_zone("Europe/Paris") do
        moved = "DTSTART:20270322T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO"
        expect(rule.with_time_from(moved, at: Time.utc(2027, 3, 22, 17, 45, 30)))
          .to eq("DTSTART;TZID=America/Toronto:20270301T134530\nRRULE:FREQ=WEEKLY;BYDAY=MO\nEXDATE:20270308T184530Z")
      end
    end

    it "keeps the start date and the exclusions and takes the Toronto time of day of the new start for the same repeat" do
      # 18:30Z on 2027-03-22 is 14:30 daylight time; 14:30 on 2027-03-01 is 19:30Z
      expect(rule.with_time_from("DTSTART:20270322T183000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO", at: Time.utc(2027, 3, 1, 19, 30))).to eq(
        "DTSTART;TZID=America/Toronto:20270301T143000\nRRULE:FREQ=WEEKLY;BYDAY=MO\nEXDATE:20270308T193000Z"
      )
    end

    # The dialog shows the date a series repeats until and the form writes the end of that day, whatever time the
    # stored end has: a series cut before the calendar release ends 24 hours before an occurrence.
    describe "with an end at another time of the date the dialog shows" do
      let(:posted) { "FREQ=DAILY;UNTIL=20270322T035959Z" }

      def updated(stored, new_body)
        start = "DTSTART;TZID=America/Toronto:20270301T100000"
        stored_rule = rule("#{start}\nRRULE:#{stored}\nEXDATE:20270308T150000Z")
        stored_rule.with_time_from("#{start}\nRRULE:#{new_body}", at: series_start).lines(chomp: true).drop(1)
      end

      ["FREQ=DAILY;UNTIL=20270321T140000Z", "FREQ=DAILY;UNTIL=20270321T120000", "FREQ=DAILY;UNTIL=20270321",
       "UNTIL=20270321T140000Z;FREQ=DAILY"].each do |stored|
        it "counts #{stored.inspect} as the same repeat and takes the posted end" do
          expect(updated(stored, posted)).to eq(["RRULE:#{posted}", "EXDATE:20270308T150000Z"])
        end
      end

      it "takes a posted text with a start and no rule as it is" do
        posted_text = "DTSTART;TZID=America/Toronto:20270301T100000"
        expect(rule.with_time_from(posted_text, at: series_start)).to eq(posted_text)
      end

      it "takes the new rule as it is for two different ends that are no dates" do
        expect(updated("FREQ=DAILY;UNTIL=20271399T000000Z", "FREQ=DAILY;UNTIL=20271398T000000Z"))
          .to eq(["RRULE:FREQ=DAILY;UNTIL=20271398T000000Z"])
      end

      daily = "FREQ=DAILY;UNTIL=20270321T140000Z"
      it "takes the new rule as it is for two ends that differ and hold no digits" do
        expect(updated("FREQ=DAILY;UNTIL=T", "FREQ=DAILY;UNTIL=Z")).to eq(["RRULE:FREQ=DAILY;UNTIL=Z"])
      end

      { "another end date" => ["FREQ=DAILY;UNTIL=20270320T140000Z", "FREQ=DAILY;UNTIL=20270322T035959Z"],
        "another frequency" => [daily, "FREQ=WEEKLY;UNTIL=20270322T035959Z"],
        "other weekdays" => ["FREQ=WEEKLY;BYDAY=MO;UNTIL=20270321T140000Z",
                             "FREQ=WEEKLY;BYDAY=TU;UNTIL=20270322T035959Z"],
        "an end no longer there" => [daily, "FREQ=DAILY"],
        "a posted end that is no date" => [daily, "FREQ=DAILY;UNTIL=20271399T000000Z"],
        "a posted end with no digits" => [daily, "FREQ=DAILY;UNTIL=T"] }
        .each do |change, (stored, new_body)|
        it "takes the new rule as it is for #{change}" do
          expect(updated(stored, new_body)).to eq(["RRULE:#{new_body}"])
        end
      end
    end

    # An exclusion hides the occurrence that starts at its instant, so it has to move with the series.
    describe "with exclusions" do
      let(:zone) { ActiveSupport::TimeZone["America/Toronto"] }

      # The EXDATE lines after a daily series first held at `first` is moved to `to` on the clock.
      def moved(exclusions, to: [14, 30], first: [2027, 3, 1, 10])
        first = zone.local(*first)
        posted = "DTSTART;TZID=America/Toronto:#{first.strftime('%Y%m%dT%H%M%S')}\nRRULE:FREQ=DAILY"
        at = first.change(hour: to.first, min: to.last)
        described_class.new("#{posted}\n#{exclusions}", first).with_time_from(posted, at: at).lines(chomp: true).drop(2)
      end

      { "a UTC stamp" => "EXDATE:20270308T150000Z",
        "a wall-clock time" => "EXDATE:20270308T100000",
        "a wall-clock time in Toronto" => "EXDATE;TZID=America/Toronto:20270308T100000",
        "a wall-clock time in another zone" => "EXDATE;TZID=Europe/Paris:20270308T160000" }.each do |form, line|
        it "moves an exclusion written as #{form} to the new time of its date" do
          expect(moved(line)).to eq(["EXDATE:20270308T193000Z"])
        end
      end

      it "moves a plain date, which is midnight, with a series that starts at midnight" do
        expect(moved("EXDATE;VALUE=DATE:20270308", first: [2027, 3, 1], to: [1, 0])).to eq(["EXDATE:20270308T060000Z"])
      end

      it "moves each value of a line that lists several, and keeps one that has another time" do
        line = "EXDATE;TZID=America/Toronto:20270308T100000,20270309T120000,20270320T100000"
        other_time = "EXDATE;TZID=America/Toronto:20270309T120000"
        expect(moved(line)).to eq([other_time, "EXDATE:20270308T193000Z", "EXDATE:20270320T183000Z"])
      end

      it "leaves an exclusion at another time than the series, and a value that is no date, as they are written" do
        expect(moved("EXDATE:20270308T170000Z\nEXDATE:someday")).to eq(["EXDATE:20270308T170000Z", "EXDATE:someday"])
      end

      # Left from an earlier change of time: it hides nothing now, and would hide a day people see at the new time.
      it "gives an exclusion that is at the new time the old time, so no day disappears" do
        expect(moved("EXDATE:20270308T193000Z")).to eq(["EXDATE:20270308T150000Z"])
      end

      it "keeps the values with another time together, under the line's own zone" do
        line = "EXDATE;TZID=America/Toronto:20270308T100000,20270309T120000,20270310T120000"
        expect(moved(line))
          .to eq(["EXDATE;TZID=America/Toronto:20270309T120000,20270310T120000", "EXDATE:20270308T193000Z"])
      end

      it "reads the values of a line with spaces around its commas" do
        expect(moved("EXDATE:20270308T150000Z , 20270309T150000Z"))
          .to eq(["EXDATE:20270308T193000Z", "EXDATE:20270309T193000Z"])
      end

      it "leaves a line that is no exclusion as it is written, whatever times it holds" do
        expect(moved("RDATE:20270308T150000Z")).to eq(["RDATE:20270308T150000Z"])
      end

      it "takes the date and the time in Toronto whatever zone the app is in" do
        Time.use_zone("Asia/Tokyo") do
          expect(moved("EXDATE:20270309T043000Z", first: [2027, 3, 1, 23, 30], to: [22, 0]))
            .to eq(["EXDATE:20270309T030000Z"])
        end
      end

      it "leaves the exclusions as they are written when the time does not change" do
        expect(moved("EXDATE;TZID=America/Toronto:20270308T100000", to: [10, 0]))
          .to eq(["EXDATE;TZID=America/Toronto:20270308T100000"])
      end

      it "takes the date of the exclusion in Toronto, late in the evening" do
        expect(moved("EXDATE:20270309T043000Z", first: [2027, 3, 1, 23, 30], to: [22, 0]))
          .to eq(["EXDATE:20270309T030000Z"])
      end

      it "takes the offset of the excluded date, not of the series start" do
        expect(moved("EXDATE:20270705T140000Z", first: [2027, 1, 4, 10])).to eq(["EXDATE:20270705T183000Z"])
      end

      it "moves the 03:30 of a 02:30 series on the day the clocks go forward, and back to it" do
        expect(moved("EXDATE:20270314T073000Z", first: [2027, 3, 7, 2, 30], to: [10, 0]))
          .to eq(["EXDATE:20270314T140000Z"])
        expect(moved("EXDATE:20270314T140000Z", first: [2027, 3, 7, 10], to: [2, 30]))
          .to eq(["EXDATE:20270314T073000Z"])
      end

      it "moves the first 01:30 of the night the clocks go back" do
        expect(moved("EXDATE:20271107T053000Z", first: [2027, 10, 31, 1, 30], to: [10, 0]))
          .to eq(["EXDATE:20271107T150000Z"])
      end
    end

    it "keeps the Toronto date of a late-evening start" do
      # 23:30 on Monday 2027-03-01 is 04:30Z on the Tuesday; moved to 22:00
      late = "DTSTART:20270302T043000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO"
      expect(rule(late).with_time_from("DTSTART;TZID=America/Toronto:20270322T220000\nRRULE:FREQ=WEEKLY;BYDAY=MO", at: Time.utc(2027, 3, 2, 3)))
        .to eq("DTSTART;TZID=America/Toronto:20270301T220000\nRRULE:FREQ=WEEKLY;BYDAY=MO")
    end

    it "takes the new rule as it is when the repeat changed" do
      changed = "DTSTART:20270322T183000Z\nRRULE:FREQ=WEEKLY;BYDAY=TU"
      expect(rule.with_time_from(changed, at: series_start)).to eq(changed)
    end

    it "keeps the series' own time when the new start is the series start, whatever time the new rule starts at" do
      expect(rule.with_time_from("DTSTART;TZID=America/Toronto:20270322T033000\nRRULE:FREQ=WEEKLY;BYDAY=MO", at: series_start))
        .to eq("DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO\nEXDATE:20270308T150000Z")
    end

    it "takes the new rule as it is when either rule has no start" do
      expect(rule.with_time_from("RRULE:FREQ=WEEKLY;BYDAY=MO", at: series_start)).to eq("RRULE:FREQ=WEEKLY;BYDAY=MO")
      expect(rule("RRULE:FREQ=WEEKLY;BYDAY=MO").with_time_from(weekly, at: series_start)).to eq(weekly)
    end
  end
end
