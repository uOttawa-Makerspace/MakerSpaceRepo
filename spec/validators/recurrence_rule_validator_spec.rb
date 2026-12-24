# frozen_string_literal: true

require "rails_helper"

# recurrence_rule is blank or an RRULE with FREQ DAILY/WEEKLY/MONTHLY/YEARLY.
RSpec.describe RecurrenceRuleValidator do
  let(:model) do
    Class.new do
      include ActiveModel::Model
      attr_accessor :recurrence_rule
      validates :recurrence_rule, recurrence_rule: true
      def self.name = "Thing"
    end
  end

  def errors_for(rule)
    thing = model.new(recurrence_rule: rule)
    thing.valid?
    thing.errors[:recurrence_rule]
  end

  # exactly what rrule.js toString() produces from the two forms
  VALIDATOR_FORM_RULES = {
    "daily" => "DTSTART:20270301T150000Z\nRRULE:FREQ=DAILY",
    "daily until" => "DTSTART:20270301T150000Z\nRRULE:FREQ=DAILY;UNTIL=20270331T235959Z",
    "daily with days" => "DTSTART:20270301T150000Z\nRRULE:FREQ=DAILY;BYDAY=MO,TU",
    "weekly" => "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR",
    "weekly until" => "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;UNTIL=20270331T235959Z;BYDAY=MO",
    "weekly count" => "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;COUNT=4;BYDAY=MO",
    "monthly" => "DTSTART:20270301T150000Z\nRRULE:FREQ=MONTHLY",
    "monthly until byday" => "DTSTART:20270301T150000Z\nRRULE:FREQ=MONTHLY;UNTIL=20271231T235959Z;BYDAY=MO",
    "monthly count" => "DTSTART:20270301T150000Z\nRRULE:FREQ=MONTHLY;COUNT=6",
    "yearly" => "DTSTART:20270301T150000Z\nRRULE:FREQ=YEARLY",
    "with EXDATE" => "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO\nEXDATE:20270308T150000Z",
    "without DTSTART" => "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4",
    "UNTIL without Z" => "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;UNTIL=20270331T235959;BYDAY=MO",
    "TZID DTSTART" => "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO",
    "CRLF" => "DTSTART:20270301T150000Z\r\nRRULE:FREQ=WEEKLY;BYDAY=MO\r\nEXDATE:20270308T150000Z\r\n",
    "following editor rewritten UNTIL" => "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270314T150000Z\nEXDATE:20270308T150000Z",
    "leading whitespace" => "  DTSTART:20270301T150000Z\n  RRULE:FREQ=DAILY"
  }.freeze

  VALIDATOR_FORM_RULES.each do |name, rule|
    it "accepts #{name}" do
      expect(errors_for(rule)).to eq([])
    end
  end

  it "accepts nil and blank" do
    expect(errors_for(nil)).to eq([])
    expect(errors_for("")).to eq([])
    expect(errors_for("  \n")).to eq([])
  end

  %w[SECONDLY MINUTELY HOURLY].each do |freq|
    it "rejects FREQ=#{freq} in every shape" do
      [
        "RRULE:FREQ=#{freq}",
        "DTSTART:20270301T150000Z\nRRULE:FREQ=#{freq};COUNT=5",
        "DTSTART:20270301T150000Z\nRRULE:FREQ=#{freq};UNTIL=20270331T235959Z",
        "RRULE:INTERVAL=2;FREQ=#{freq}", "FREQ=#{freq}"
      ].each do |rule|
        expected = rule.include?("RRULE:") ? RecurrenceRuleValidator::MESSAGE : RecurrenceRuleValidator::UNPARSEABLE
        expect(errors_for(rule)).to eq([expected]), rule.inspect
      end
    end
  end

  it "rejects a sub-daily rule hidden behind a valid one (a second RRULE line is refused)" do
    expect(errors_for("RRULE:FREQ=DAILY\nRRULE:FREQ=MINUTELY")).to eq([I18n.t("errors.calendar.rule_one_line")])
  end

  it "rejects a repeated FREQ even when the last one is allowed" do
    ["RRULE:FREQ=DAILY;FREQ=MINUTELY", "RRULE:FREQ=MINUTELY;FREQ=DAILY", "RRULE:FREQ=DAILY;FREQ=DAILY"].each do |rule|
      expect(errors_for(rule)).not_to be_empty, rule.inspect
    end
  end

  it "rejects a rule whose first FREQ is allowed but a later one is sub-daily, with the sub-daily message" do
    expect(errors_for("DTSTART:20270301T150000Z\nRRULE:FREQ=DAILY;FREQ=MINUTELY")).not_to be_empty
  end

  %w[BYHOUR=0,1 BYMINUTE=0,30 BYSECOND=0 BYSETPOS=1].each do |part|
    it "rejects #{part}" do
      expect(errors_for("DTSTART:20270301T150000Z\nRRULE:FREQ=DAILY;#{part}")).to eq([RecurrenceRuleValidator::MESSAGE])
      expect(errors_for("RRULE:FREQ=DAILY;byhour=1;#{part}")).not_to be_empty
    end
  end

  it "rejects a bare rule without an RRULE: line (the controllers' parser cannot read it)" do
    expect(errors_for("FREQ=DAILY;COUNT=3")).to eq([RecurrenceRuleValidator::UNPARSEABLE])
    expect(errors_for("DTSTART:20270301T150000Z\nFREQ=DAILY")).to eq([RecurrenceRuleValidator::UNPARSEABLE])
  end

  it "caps the length" do
    long = "DTSTART:20270301T150000Z\nRRULE:FREQ=DAILY\n" + ("EXDATE:20270308T150000Z\n" * 100)
    expect(long.length).to be > 2000
    expect(errors_for(long)).to eq([RecurrenceRuleValidator::TOO_LONG])
  end

  it "reads leading whitespace and CRLF the same as the series edits' parser" do
    rule = "  DTSTART:20270301T150000Z\r\n  RRULE:FREQ=DAILY;COUNT=2\r\n"
    expect(RecurrenceRule.new(rule, nil).without_occurrence(Time.utc(2027, 3, 2, 15))).to eq(
      "DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=DAILY;COUNT=2\nEXDATE:20270302T150000Z"
    )
    expect(RecurrenceRule.rule_body(rule)).to eq("FREQ=DAILY;COUNT=2")
  end

  it "accepts a rule whose start is a UTC stamp or Toronto wall-clock time" do
    expect(errors_for("DTSTART:20270301T150000Z\nRRULE:FREQ=DAILY;COUNT=2")).to eq([])
    expect(errors_for("DTSTART;TZID=America/Toronto:20270301T100000\nRRULE:FREQ=DAILY;COUNT=2")).to eq([])
  end

  it "accepts a floating start (no Z, no zone)" do
    expect(errors_for("DTSTART:20270301T100000\nRRULE:FREQ=DAILY;COUNT=2")).to eq([])
  end

  it "accepts a start line with no stamp, which the series edits read as no start" do
    expect(errors_for("DTSTART:\nRRULE:FREQ=DAILY")).to eq([])
  end

  it "rejects a start line that the series edits cannot read" do
    [
      "DTSTART;TZID=Nowhere/Land:20270301T100000\nRRULE:FREQ=DAILY",
      "DTSTART:garbage\nRRULE:FREQ=DAILY",
      "DTSTART:20271345T250000Z\nRRULE:FREQ=DAILY",
      "DTSTART:20270301T150000Z\nDTSTART:garbage\nRRULE:FREQ=DAILY",
      "DTSTART:20270301T100000:extra\nRRULE:FREQ=DAILY",
      "DTSTART;TZID=America/Toronto:20270301\nRRULE:FREQ=DAILY"
    ].each do |rule|
      expect(errors_for(rule)).to eq([RecurrenceRuleValidator::UNPARSEABLE]), rule.inspect
    end
  end

  it "rejects out-of-range numbers the repeat library would accept" do
    ["FREQ=DAILY;BYYEARDAY=400", "FREQ=WEEKLY;BYMONTHDAY=0", "FREQ=YEARLY;BYMONTH=13", "FREQ=MONTHLY;BYMONTHDAY=1,x", "FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO"].each do |body|
      expect(errors_for("RRULE:#{body}")).to eq([RecurrenceRuleValidator::UNPARSEABLE]), body
    end
  end

  it "accepts BYDAY ordinals as RFC 5545 allows them for each frequency" do
    ["FREQ=MONTHLY;BYDAY=2MO", "FREQ=MONTHLY;BYDAY=-1FR,+2TU", "FREQ=MONTHLY;BYDAY=5MO,-5SU", "FREQ=YEARLY;BYDAY=53MO", "FREQ=YEARLY;BYDAY=-53MO,20TU",
     "FREQ=YEARLY;BYMONTH=2;BYDAY=5MO", "FREQ=WEEKLY;BYDAY=MO,SU", "FREQ=DAILY;BYDAY=MO,TU", "FREQ=DAILY;WKST=SU"].each do |body|
      expect(errors_for("RRULE:#{body}")).to eq([]), body
    end
  end

  it "refuses an ordinal that does not fit the frequency, without raising (the repeat library raises on some)" do
    ["FREQ=MONTHLY;BYDAY=53MO", "FREQ=MONTHLY;BYDAY=6MO", "FREQ=MONTHLY;BYDAY=-6FR", "FREQ=YEARLY;BYMONTH=3;BYDAY=53MO", "FREQ=YEARLY;BYMONTH=3;BYDAY=6MO",
     "FREQ=WEEKLY;BYDAY=2MO", "FREQ=WEEKLY;BYDAY=-1FR", "FREQ=DAILY;BYDAY=1MO"].each do |body|
      expect { expect(errors_for("RRULE:#{body}")).to eq([RecurrenceRuleValidator::UNPARSEABLE]) }.not_to raise_error, body
    end
  end

  it "refuses a rule with more than one RRULE line, without expanding any of them" do
    many = "DTSTART:20270301T150000Z\n#{Array.new(40) { 'RRULE:FREQ=DAILY;BYMONTH=2;BYMONTHDAY=30' }.join("\n")}"
    taken = 0
    allow_any_instance_of(RRule::Frequency).to receive(:advance).and_wrap_original { |m, *a| taken += 1; m.call(*a) }
    expect(errors_for(many)).to eq([I18n.t("errors.calendar.rule_one_line")])
    expect(errors_for("RRULE:FREQ=DAILY\nRRULE:FREQ=WEEKLY;BYDAY=MO")).to eq([I18n.t("errors.calendar.rule_one_line")])
    expect(taken).to eq(0)
    expect(I18n.t("errors.calendar.rule_one_line", locale: :fr)).not_to eq(I18n.t("errors.calendar.rule_one_line"))
  end

  it "rejects a BYDAY or WKST that is not a weekday with a valid ordinal" do
    ["FREQ=WEEKLY;BYDAY=XX", "FREQ=MONTHLY;BYDAY=54MO", "FREQ=MONTHLY;BYDAY=0MO", "FREQ=MONTHLY;BYDAY=-54FR", "FREQ=WEEKLY;BYDAY=mo",
     "FREQ=WEEKLY;BYDAY=", "FREQ=WEEKLY;BYDAY=MO,,TU", "FREQ=WEEKLY;WKST=XX", "FREQ=WEEKLY;WKST=MO,TU"].each do |body|
      expect(errors_for("RRULE:#{body}")).to eq([RecurrenceRuleValidator::UNPARSEABLE]), body
    end
  end

  it "rejects an UNTIL that is not a date, or a date and a time with seconds" do
    %w[20271231T1200 20271231T12 20271231T1200Z 20271231Z garbage].push("").each do |value|
      body = "FREQ=DAILY;UNTIL=#{value}"
      expect(errors_for("RRULE:#{body}")).to eq([RecurrenceRuleValidator::UNPARSEABLE]), body
    end
    %w[20271231 20271231T120000 20271231T120000Z].each do |value|
      body = "FREQ=DAILY;UNTIL=#{value}"
      expect(errors_for("RRULE:#{body}")).to eq([]), body
    end
  end

  it "rejects a negative or out-of-range BYMONTH, which cannot count from the end" do
    ["FREQ=YEARLY;BYMONTH=-1", "FREQ=YEARLY;BYMONTH=0", "FREQ=YEARLY;BYMONTH=13", "FREQ=YEARLY;BYMONTH=1,-2"].each do |body|
      expect(errors_for("RRULE:#{body}")).to eq([RecurrenceRuleValidator::UNPARSEABLE]), body
    end
  end

  it "rejects lower-case and unknown rule part names" do
    ["freq=daily", "FREQ=DAILY;until=20270331", "FREQ=DAILY;byday=MO", "FREQ=DAILY;X-FOO=1", "FREQ=DAILY;BYWKST=1", "FREQ=DAILY;;COUNT=2"].each do |body|
      expect(errors_for("RRULE:#{body}")).to eq([RecurrenceRuleValidator::UNPARSEABLE]), body
    end
  end

  it "rejects a rule that repeats a part name, so the last value cannot hide the first" do
    ["FREQ=DAILY;BYMONTH=99;BYMONTH=2", "FREQ=DAILY;COUNT=1;COUNT=9999999999", "FREQ=DAILY;FREQ=WEEKLY", "FREQ=WEEKLY;BYDAY=XX;BYDAY=MO"].each do |body|
      expect(errors_for("RRULE:#{body}")).to eq([RecurrenceRuleValidator::UNPARSEABLE]), body
    end
  end

  describe "a value the calendars cannot read" do
    # One list for both sides: the browser half is spec/javascript/calendars/recurrence_rule_texts.test.js, which gives
    # each `feed` text (what the events feed sends) to rrule.js.
    texts = JSON.parse(File.read(File.expand_path("../fixtures/files/recurrence_rule_texts.json", __dir__)))
    refused = texts["refused_and_unreadable_by_the_browser"].map { |text| text["stored"] } + texts["refused"]

    refused.each do |rule|
      it "is refused: #{rule.inspect}" do
        expect(errors_for(rule)).to eq([RecurrenceRuleValidator::UNPARSEABLE])
      end
    end

    texts["refused_by_name"].each do |name, rule|
      it "is refused: #{name}" do
        expect(errors_for(rule)).to eq([RecurrenceRuleValidator::UNPARSEABLE])
      end
    end

    texts["accepted"].each do |text|
      it "is not one of these: #{text['stored'].inspect}" do
        expect(errors_for(text["stored"])).to be_empty
      end
    end

    it "is sent to the browser as the shared list has it" do
      (texts["accepted"] + texts["refused_and_unreadable_by_the_browser"]).each do |text|
        sent = RecurrenceRule.new(text["stored"], Time.utc(2027, 3, 1, 15)).in_toronto_time
        expect(sent).to eq(text["feed"]), text["stored"]
      end
    end

    it "keeps the message a rule already had" do
      expect(errors_for("RRULE:FREQ=HOURLY\nEXDATE:20271308")).to eq([RecurrenceRuleValidator::MESSAGE])
    end

    it "is judged by none of this in an imported calendar, whose rules are as before" do
      start = RecurrenceRule::ZONE.local(2027, 1, 5, 9)
      expect(described_class.error_for("RRULE:FREQ=DAILY;UNTIL= 20270331", start, described_class::IMPORTED)).to be_nil
    end
  end

  describe "a rule that never has an occurrence" do
    let(:never) { I18n.t("errors.calendar.rule_never_repeats") }
    let(:start) { RecurrenceRule::ZONE.local(2027, 1, 31, 9) }

    def steps
      count = 0
      allow_any_instance_of(RRule::Frequency).to receive(:advance).and_wrap_original do |original, *args|
        count += 1
        original.call(*args)
      end
      yield
      count
    end

    it "is refused, with a message in English and French" do
      ["FREQ=DAILY;BYMONTH=2;BYMONTHDAY=30", "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30", "FREQ=YEARLY;BYMONTH=4;BYMONTHDAY=31",
       "FREQ=MONTHLY;BYMONTH=2;BYMONTHDAY=31;INTERVAL=2", "FREQ=DAILY;BYMONTH=2;BYMONTHDAY=30;COUNT=3"].each do |body|
        expect(errors_for("RRULE:#{body}")).to eq([never]), body
      end
      expect(never).to include("never")
      I18n.with_locale(:fr) { expect(errors_for("RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30")).to eq([I18n.t("errors.calendar.rule_never_repeats")]) }
      expect(I18n.t("errors.calendar.rule_never_repeats", locale: :fr)).not_to eq(never)
    end

    it "is refused when its count is zero, however zero is written, for stored and imported rules" do
      %w[0 00 +0 -0].each do |count|
        expect(errors_for("RRULE:FREQ=DAILY;COUNT=#{count}")).to eq([never]), count
        imported = "RRULE:FREQ=WEEKLY;COUNT=#{count};BYDAY=MO"
        expect(described_class.error_for(imported, start, described_class::IMPORTED)).to eq(never), count
      end
    end

    it "judges a rule with a count as the calendar repeats it: a yearly day of the month is in any month" do
      april = RecurrenceRule::ZONE.local(2027, 4, 10, 9)
      expect(described_class.error_for("RRULE:FREQ=YEARLY;BYMONTHDAY=31", april)).to eq(never)
      expect(described_class.error_for("RRULE:FREQ=YEARLY;BYMONTHDAY=31;COUNT=3", april)).to be_nil
    end

    it "is judged from the series start, which the rule can depend on" do
      expect(described_class.error_for("RRULE:FREQ=MONTHLY;BYMONTH=2", start)).to eq(never) # the 31st of February
      expect(described_class.error_for("RRULE:FREQ=MONTHLY;BYMONTH=2", RecurrenceRule::ZONE.local(2027, 1, 15, 9))).to be_nil
    end

    it "accepts rules that repeat rarely or have already ended" do
      ["FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=29", "FREQ=YEARLY;BYMONTH=2;BYDAY=5MO", "FREQ=YEARLY;BYMONTH=2;BYDAY=-1MO,5TU,5WE,5TH,5FR,5SA,5SU", "FREQ=YEARLY;INTERVAL=9", "FREQ=MONTHLY;BYDAY=5MO", "FREQ=WEEKLY;INTERVAL=5;BYDAY=MO",
       "FREQ=DAILY;UNTIL=20200101T000000Z", "FREQ=DAILY;COUNT=1"].each do |body|
        expect(described_class.error_for("RRULE:#{body}", start)).to be_nil, body
      end
    end

    it "takes a few steps for a normal rule, and a bounded number for a rule that never matches" do
      expect(steps { described_class.error_for("RRULE:FREQ=WEEKLY;BYDAY=MO,WE", start) }).to be <= 3
      expect(steps { described_class.error_for("RRULE:FREQ=DAILY", start) }).to be <= 3
      expect(steps { described_class.error_for("RRULE:FREQ=YEARLY;BYMONTH=2;BYDAY=5MO", start) }).to be <= 45 # one step a year until 2044
      expect(steps { described_class.error_for("RRULE:FREQ=DAILY;BYMONTH=2;BYMONTHDAY=30", start) }).to be <= 42 * 366 # the 40-year horizon, to the end of its year
    end
  end

  describe "asked directly" do
    def error(body, start = RecurrenceRule::ZONE.local(2027, 1, 5, 9))
      described_class.error_for("RRULE:#{body}", start)
    end

    it "needs no start, and refuses no value at all" do
      expect(described_class.error_for("RRULE:FREQ=DAILY")).to be_nil
      expect(described_class.error_for(nil)).to eq(RecurrenceRuleValidator::UNPARSEABLE)
    end

    it "refuses a frequency it does not know, and a rule without one whatever else it holds" do
      ["FREQ=FORTNIGHTLY", "FREQ=", "COUNT=3", "BYHOUR=1"].each do |body|
        expect(error(body)).to eq(RecurrenceRuleValidator::UNPARSEABLE), body
      end
    end

    it "refuses a count or interval the repeat library cannot use" do
      %w[FREQ=DAILY;COUNT=abc FREQ=DAILY;COUNT=-1 FREQ=DAILY;COUNT= FREQ=DAILY;COUNT
         FREQ=DAILY;INTERVAL=0 FREQ=DAILY;INTERVAL=x].each do |body|
        expect(error(body)).to eq(RecurrenceRuleValidator::UNPARSEABLE), body
      end
    end

    it "refuses a part with two equals signs, or with none" do
      ["FREQ=DAILY;BYMONTH=2=99", "FREQ=DAILY;UNTIL", "FREQ=DAILY;BYDAY"].each do |body|
        expect(error(body)).to eq(RecurrenceRuleValidator::UNPARSEABLE), body
      end
    end

    it "allows a weekday ordinal for a weekly rule neither with nor without a month" do
      expect(error("FREQ=WEEKLY;BYMONTH=2;BYDAY=2MO")).to eq(RecurrenceRuleValidator::UNPARSEABLE)
      expect(error("FREQ=WEEKLY;BYDAY=2MO")).to eq(RecurrenceRuleValidator::UNPARSEABLE)
      expect(error("FREQ=YEARLY;BYMONTH=2;BYDAY=2MO")).to be_nil
    end

    it "judges a rule that has ended by its pattern, wherever COUNT and UNTIL stand in it" do
      ["UNTIL=20200101T000000Z;FREQ=DAILY", "FREQ=DAILY;COUNT=3;UNTIL=20200101T000000Z"].each do |body|
        expect(error(body)).to be_nil, body
      end
    end

    it "judges a rule from the Toronto date of the start" do
      # 02:00 UTC on 1 February is still 31 January in Toronto, and February has no 31st
      Time.use_zone("UTC") do
        expect(error("FREQ=MONTHLY;BYMONTH=2", Time.utc(2027, 2, 1, 2)))
          .to eq(I18n.t("errors.calendar.rule_never_repeats"))
        expect(error("FREQ=MONTHLY;BYMONTH=2", Time.utc(2027, 2, 1, 12))).to be_nil
      end
    end

    it "looks further ahead for a longer interval" do
      # every 45th year from 2027: the first 29 February is in 2072
      expect(error("FREQ=YEARLY;INTERVAL=45;BYMONTH=2;BYMONTHDAY=29")).to be_nil
    end
  end

  it "judges an event's rule from its own start" do
    never = I18n.t("errors.calendar.rule_never_repeats")
    errors = lambda do |day|
      start = RecurrenceRule::ZONE.local(2027, 1, day, 9)
      build(:event, start_time: start, end_time: start + 1.hour, recurrence_rule: "RRULE:FREQ=MONTHLY;BYMONTH=2")
        .tap(&:valid?).errors[:recurrence_rule]
    end

    expect(errors.call(31)).to eq([never])
    expect(errors.call(15)).to eq([])
  end

  it "does not hide an error that is not about the rule's text" do
    allow(RRule::Rule).to receive(:new).and_raise("bug")
    expect { errors_for("RRULE:FREQ=DAILY") }.to raise_error("bug")
  end

  it "rejects a missing FREQ and garbage" do
    ["COUNT=3", "RRULE:BYDAY=MO", "garbage", "NOT A RULE", "INVALID_RULE", "FREQ=", "FREQ=FORTNIGHTLY", "freq=daily",
     "DTSTART:20270301T150000Z", "RRULE:", "FREQ=DAILY;COUNT=abc;INTERVAL=x"].each do |rule|
      expect(errors_for(rule)).to eq([RecurrenceRuleValidator::UNPARSEABLE]).or(eq([RecurrenceRuleValidator::MESSAGE])), rule.inspect
      expect(errors_for(rule)).not_to be_empty, rule.inspect
    end
  end

  it "refuses a yearly weekday ordinal above five when the rule has BYMONTH, which the repeat library raises a TypeError for" do
    expect(errors_for("RRULE:FREQ=YEARLY;BYMONTH=2;BYDAY=53MO")).to eq([RecurrenceRuleValidator::UNPARSEABLE])
    expect(described_class.error_for("RRULE:FREQ=YEARLY;BYMONTH=2;BYDAY=53MO", RecurrenceRule::ZONE.local(2027, 1, 5, 9), described_class::IMPORTED))
      .to eq(RecurrenceRuleValidator::UNPARSEABLE)
  end

  describe "for the rules of an imported calendar" do
    def imported(rule) = described_class.error_for("RRULE:#{rule}", RecurrenceRule::ZONE.local(2027, 1, 5, 9), described_class::IMPORTED)

    it "allows BYSETPOS and BYWEEKNO, which stored rules refuse" do
      expect(imported("FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1")).to be_nil
      expect(imported("FREQ=YEARLY;BYWEEKNO=3;BYDAY=MO")).to be_nil
      expect(errors_for("RRULE:FREQ=MONTHLY;BYDAY=MO;BYSETPOS=1")).to eq([RecurrenceRuleValidator::MESSAGE])
      expect(errors_for("RRULE:FREQ=YEARLY;BYWEEKNO=3")).to eq([RecurrenceRuleValidator::UNPARSEABLE])
    end

    it "checks their values and still refuses what the engine cannot expand" do
      %w[FREQ=MONTHLY;BYDAY=MO;BYSETPOS=0 FREQ=MONTHLY;BYDAY=MO;BYSETPOS=367 FREQ=YEARLY;BYWEEKNO=0 FREQ=YEARLY;BYWEEKNO=54].each do |rule|
        expect(imported(rule)).to eq(RecurrenceRuleValidator::UNPARSEABLE), rule
      end
      expect(imported("FREQ=HOURLY")).to eq(RecurrenceRuleValidator::MESSAGE)
      expect(imported("FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30")).to eq(I18n.t("errors.calendar.rule_never_repeats"))
    end
  end

  it "is applied by Event and StaffUnavailability" do
    expect(Event.validators_on(:recurrence_rule).map(&:class)).to include(described_class)
    expect(StaffUnavailability.validators_on(:recurrence_rule).map(&:class)).to include(described_class)
  end
end
