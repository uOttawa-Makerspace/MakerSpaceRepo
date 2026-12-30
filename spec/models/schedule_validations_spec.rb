# frozen_string_literal: true

require "rails_helper"

# What a new repeat has to be, asked of an unavailability. Monday 5 April 2027, 10:00 to 11:00 Toronto time.
RSpec.describe ScheduleValidations, "#repeat_must_have_a_day",
               mutant_expression: ["ScheduleValidations#repeat_must_have_a_day",
                                   "ScheduleValidations#leaves_a_day?"] do
  let(:start) { Time.utc(2027, 4, 5, 14) }
  let(:no_day) { "RRULE:FREQ=DAILY;UNTIL=20270404T235959Z" }
  let(:message) { I18n.t("errors.calendar.rule_without_days") }

  def errors_of(rule, start_time: start, end_time: start + 1.hour)
    record = build(:staff_unavailability, recurrence_rule: rule, start_time: start_time, end_time: end_time)
    record.valid?
    record.errors
  end

  it "refuses a repeat that makes no day" do
    expect(errors_of(no_day)[:base]).to eq([message])
  end

  it "takes a repeat with a day, and no repeat at all" do
    ["RRULE:FREQ=DAILY;COUNT=2", "", nil].each { |rule| expect(errors_of(rule)).to be_empty }
  end

  it "leaves a missing start or end to the messages about them" do
    [errors_of(no_day, start_time: nil), errors_of(no_day, end_time: nil)].each do |errors|
      expect(errors[:base]).to be_empty
    end
  end

  it "leaves a repeat that is refused already to what is said of it" do
    errors = errors_of("#{no_day};BYHOUR=9")

    expect(errors[:recurrence_rule]).to be_present
    expect(errors[:base]).to be_empty
  end

  it "reads the start in Toronto whatever zone the app is in" do
    # Monday 22:00 in Toronto is Tuesday in Tokyo, where a week of Mondays would start after the end of this one
    monday_night = Time.utc(2027, 4, 6, 2)
    rule = "RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270406T035959Z"

    Time.use_zone("Asia/Tokyo") do
      expect(errors_of(rule, start_time: monday_night.in_time_zone, end_time: monday_night + 1.hour)).to be_empty
    end
  end

  it "keeps a series whose stored rule cannot be expanded when a day is split from it" do
    series = create(:staff_unavailability, start_time: start, end_time: start + 1.hour,
                                           recurrence_rule: "RRULE:FREQ=DAILY")
    series.update_columns(recurrence_rule: "RRULE:FREQ=HOURLY")

    expect do
      series.split_out_occurrence!(start, title: "Once", start_time: start, end_time: start + 1.hour)
    end.to raise_error(ActiveRecord::RecordInvalid)
    expect(StaffUnavailability.pluck(:id)).to eq([series.id])
  end
end

RSpec.describe ScheduleValidations, "#weekly_frequency_must_contain_days",
               mutant_expression: "ScheduleValidations#weekly_frequency_must_contain_days" do
  def errors_of(rule)
    record = build(:staff_unavailability, recurrence_rule: rule)
    record.valid?
    record.errors
  end

  it "asks a weekly repeat for its days" do
    expect(errors_of("RRULE:FREQ=WEEKLY").of_kind?(:recurrence_rule, :weekly_needs_days)).to be(true)
  end

  it "asks no days of another repeat, a weekly one that names them, or no repeat" do
    ["RRULE:FREQ=DAILY", "RRULE:FREQ=WEEKLY;BYDAY=MO", "", nil].each do |rule|
      expect(errors_of(rule).of_kind?(:recurrence_rule, :weekly_needs_days)).to be(false)
    end
  end
end

RSpec.describe RecurringSeries, "#any_occurrence?" do
  def series(rule)
    start = Time.utc(2027, 4, 5, 14).in_time_zone(RecurrenceRule::ZONE)
    described_class.new(rule: rule, starts_at: start, ends_at: start + 1.hour)
  end

  it "says whether the series has a day left" do
    expect(series("RRULE:FREQ=DAILY;COUNT=2").any_occurrence?).to be(true)
    expect(series("RRULE:FREQ=DAILY;COUNT=2\nEXDATE:20270405T140000Z").any_occurrence?).to be(true)
    expect(series("RRULE:FREQ=DAILY;COUNT=1\nEXDATE:20270405T140000Z").any_occurrence?).to be(false)
  end
end
