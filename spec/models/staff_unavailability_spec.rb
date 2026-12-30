# frozen_string_literal: true

require "rails_helper"

RSpec.describe StaffUnavailability, type: :model do
  let(:user) { create(:user, :staff) }
  let(:start_time) { Time.utc(2027, 3, 1, 15) }

  def build_one(**attrs)
    described_class.new({ user: user, start_time: start_time, end_time: start_time + 1.hour }.merge(attrs))
  end

  it { should belong_to(:user) }
  it { should validate_presence_of(:start_time) }
  it { should validate_presence_of(:end_time) }

  it "requires start before end (equal is invalid too)",
     mutant_expression: "ScheduleValidations#start_time_must_be_before_end_time" do
    record = build_one(end_time: start_time)
    expect(record).not_to be_valid
    expect(record.errors[:start_time]).to eq(["must be before the end time"])
    expect(build_one(end_time: start_time - 1.minute)).not_to be_valid
    expect(build_one(end_time: start_time + 1.minute)).to be_valid
  end

  it "requires BYDAY for a weekly rule" do
    record = build_one(recurrence_rule: "RRULE:FREQ=WEEKLY;INTERVAL=1")
    expect(record).not_to be_valid
    expect(record.errors[:recurrence_rule]).to eq(["must include days of the week when using weekly frequency"])
    expect(build_one(recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO")).to be_valid
    expect(build_one(recurrence_rule: "RRULE:FREQ=DAILY")).to be_valid
    expect(build_one(recurrence_rule: nil)).to be_valid
  end

  it "refuses an unparseable or sub-daily rule" do
    expect(build_one(recurrence_rule: "garbage")).not_to be_valid
    record = build_one(recurrence_rule: "RRULE:FREQ=MINUTELY")
    expect(record).not_to be_valid
    expect(record.errors[:recurrence_rule].first).to start_with("must repeat daily")
  end

  it "stores instants and reads them back in the app zone (Eastern)" do
    record = build_one.tap(&:save!).reload
    expect(record.start_time.zone).to eq("EST")
    expect(record.start_time.utc).to eq(start_time)
  end

  it "saves an unrelated change to a stored rule with an unreadable start, but validates a changed rule" do
    bad_rule = "DTSTART;TZID=Nowhere/Land:20270301T100000\nRRULE:FREQ=DAILY"
    record = build_one.tap(&:save!)
    record.update_column(:recurrence_rule, bad_rule)
    record.reload
    expect(record.update(end_time: start_time + 2.hours)).to be(true)
    expect(record.update(recurrence_rule: "#{bad_rule};COUNT=2")).to be(false)
    expect(record.errors[:recurrence_rule]).to eq([RecurrenceRuleValidator::UNPARSEABLE])
  end
end

RSpec.describe StaffUnavailability, "#feed_rows", type: :model do
  let(:zone) { RecurrenceRule::ZONE }
  let(:week) { CalendarWindow.new(zone.local(2027, 3, 14), zone.local(2027, 3, 21)) }

  let(:row) { { title: "Away", className: "unavailability", extendedProps: { name: "Ann" } } }

  it "is the row of a one-off in the window, with its Toronto offset and record id" do
    unavailability = create(:staff_unavailability, title: "Doctor", description: "Away",
                                                   start_time: zone.local(2027, 3, 15, 9), end_time: zone.local(2027, 3, 15, 11))

    expect(unavailability.feed_rows(week, row)).to eq([{
      id: unavailability.id, title: "Away", start: "2027-03-15T09:00:00-04:00", end: "2027-03-15T11:00:00-04:00",
      allDay: false, className: "unavailability",
      extendedProps: { name: "Ann", eventType: "unavailability", userId: unavailability.user_id, recordId: unavailability.id,
                       isAdminCreated: false, series: nil, occurrenceStart: "2027-03-15T13:00:00Z" }
    }])
  end

  it "marks an entry an admin created by its title, and reads one without a title" do
    hours = { start_time: zone.local(2027, 3, 15, 9), end_time: zone.local(2027, 3, 15, 11) }
    titled = create(:staff_unavailability, title: "Meeting (Admin)", **hours)
    untitled = create(:staff_unavailability, title: nil, **hours)

    expect(titled.feed_rows(week, row).sole[:extendedProps]).to include(isAdminCreated: true)
    expect(untitled.feed_rows(week, row).sole[:extendedProps]).to include(isAdminCreated: nil)
  end

  it "reads an empty repeat rule as a single entry" do
    hours = { start_time: zone.local(2027, 3, 15, 9), end_time: zone.local(2027, 3, 15, 11) }
    unavailability = create(:staff_unavailability, recurrence_rule: "", **hours)

    listed = unavailability.feed_rows(week, row).sole

    expect(listed[:id]).to eq(unavailability.id)
    expect(listed[:extendedProps][:series]).to be_nil
  end

  it "is each occurrence of a series in the window, with what the dialogs show of its repeat" do
    unavailability = create(:staff_unavailability, start_time: zone.local(2027, 1, 4, 9), end_time: zone.local(2027, 1, 4, 10),
                                                   recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO,WE")
    rows = unavailability.feed_rows(week, row)

    expect(rows.map { |row| row[:start] }).to eq(%w[2027-03-15T09:00:00-04:00 2027-03-17T09:00:00-04:00])
    expect(rows.map { |row| row[:id] }).to eq(["#{unavailability.id}@#{Time.utc(2027, 3, 15, 13).to_i}", "#{unavailability.id}@#{Time.utc(2027, 3, 17, 13).to_i}"])
    expect(rows.first[:extendedProps]).to include(recordId: unavailability.id, series: { frequency: "WEEKLY", weekdays: %w[MO WE], until: nil })
  end

  it "draws a series whose repeat cannot be read once, at its own start, marks it and reports it" do
    hours = { start_time: zone.local(2027, 3, 15, 9), end_time: zone.local(2027, 3, 15, 11) }
    unavailability = create(:staff_unavailability, recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO", **hours)
    unavailability.update_column(:recurrence_rule, "RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=garbage")
    allow(Rails.error).to receive(:report)

    listed = unavailability.feed_rows(week, row).sole

    own_times = %w[2027-03-15T09:00:00-04:00 2027-03-15T11:00:00-04:00]
    expect(listed.values_at(:id, :start, :end)).to eq([unavailability.id, *own_times])
    expect(listed[:extendedProps]).to include(series: nil, unreadableSeries: true)
    expect(Rails.error).to have_received(:report)
      .with(kind_of(RecurringSeries::UnsupportedRule), context: { unavailability_id: unavailability.id })
  end
end

RSpec.describe StaffUnavailability, "#occurrences_in", type: :model do
  it "is the occurrences in the window" do
    first = RecurrenceRule::ZONE.local(2027, 3, 15, 9)
    hours = { start_time: first, end_time: first + 1.hour }
    record = build(:staff_unavailability, recurrence_rule: "RRULE:FREQ=DAILY;COUNT=2", **hours)

    expect(record.occurrences_in(CalendarWindow.week_of(first)).map(&:starts_at)).to eq([first, first + 1.day])
  end

  # Only a rule that cannot be read is drawn once instead: any other error is a bug and is not taken for one.
  it "raises an ArgumentError of the expansion" do
    record = build(:staff_unavailability, recurrence_rule: "RRULE:FREQ=DAILY")
    series = instance_double(RecurringSeries)
    allow(series).to receive(:occurrences_in).and_raise(ArgumentError, "a bug")
    allow(RecurringSeries).to receive(:for_record).and_call_original
    allow(RecurringSeries).to receive(:for_record).with(record).and_return(series)

    expect { record.occurrences_in(CalendarWindow.week_of(record.start_time)) }.to raise_error(ArgumentError, "a bug")
  end
end

RSpec.describe StaffUnavailability, ".absences_in", type: :model do
  include SpacesSpecHelpers

  let(:zone) { RecurrenceRule::ZONE }
  let(:week) { CalendarWindow.new(zone.local(2027, 3, 14), zone.local(2027, 3, 21)) }

  it "is each staff member's stored and external-calendar occurrences in the window, by user id" do
    ann = create(:user, :staff)
    bob = create(:user, :staff)
    create(:staff_unavailability, user: ann, start_time: zone.local(2027, 3, 15, 9), end_time: zone.local(2027, 3, 15, 10))
    create(:staff_unavailability, user: ann, start_time: zone.local(2027, 4, 15, 9), end_time: zone.local(2027, 4, 15, 10))
    url = "https://calendar.example/bob.ics"
    StaffExternalUnavailability.create!(user: bob, ics_url: url)
    stub_ics(url, body: ics_document(uid: "b1", summary: "Dentist", start: zone.local(2027, 3, 16, 9), end: zone.local(2027, 3, 16, 10)))

    found = described_class.absences_in([ann.id, bob.id], week).transform_values { |busy| busy.occurrences.map { |o| o.starts_at.in_time_zone(zone).iso8601 } }
    expect(found).to eq(ann.id => ["2027-03-15T09:00:00-04:00"], bob.id => ["2027-03-16T09:00:00-04:00"])
  end

  it "counts, by user id, the linked calendars that could not be read" do
    ann = create(:user, :staff)
    read, gone = %w[read gone].map { |name| "https://calendar.example/#{name}.ics" }
    [read, gone].each { |link| StaffExternalUnavailability.create!(user: ann, ics_url: link) }
    stub_ics(read, body: ics_document)
    stub_ics(gone, status: 500)

    expect(described_class.absences_in([ann.id], week).fetch(ann.id).unreadable_calendars).to eq(1)
  end
end

RSpec.describe StaffUnavailability, "#split_out_occurrence!", type: :model do
  let(:rule) { "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO" }
  let(:series) do
    create(:staff_unavailability, recurrence_rule: rule,
                                  start_time: Time.utc(2027, 3, 1, 15), end_time: Time.utc(2027, 3, 1, 16))
  end
  let(:excluded) { Time.utc(2027, 3, 8, 14) }

  def split_out(record, from: Time.utc(2027, 3, 8, 18), to: Time.utc(2027, 3, 8, 19))
    record.split_out_occurrence!(excluded, title: "Once", description: "", start_time: from, end_time: to)
  end

  it "excludes the occurrence and saves a one-off entry for the same user" do
    split_out(series)

    expect(series.reload.recurrence_rule).to eq("#{rule}\nEXDATE:20270308T140000Z")
    expect(described_class.last).to have_attributes(title: "Once", recurrence_rule: nil, user_id: series.user_id)
  end

  it "says it saved when no opened occurrence is named" do
    expect(split_out(series)).to be(true)
  end

  it "keeps what was excluded from the series since it was loaded" do
    series
    described_class.find(series.id).update!(recurrence_rule: "#{rule}\nEXDATE:20270315T140000Z")

    split_out(series)

    expect(series.reload.recurrence_rule).to eq("#{rule}\nEXDATE:20270315T140000Z\nEXDATE:20270308T140000Z")
  end

  it "changes nothing when the one-off entry is refused" do
    series
    expect { split_out(series, from: Time.utc(2027, 3, 8, 19), to: Time.utc(2027, 3, 8, 18)) }
      .to raise_error(ActiveRecord::RecordInvalid) { |error| expect(error.record).to be_a_new(described_class) }

    expect(series.reload.recurrence_rule).to eq(rule)
    expect(described_class.count).to eq(1)
  end

  it "changes nothing when the series itself is refused" do
    series.update_column(:recurrence_rule, "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY")
    expect { split_out(series) }.to raise_error(ActiveRecord::RecordInvalid) { |error| expect(error.record).to eq(series) }

    expect(described_class.count).to eq(1)
  end

  describe "for the occurrence a dialog was opened on" do
    let(:opened) { Time.utc(2027, 3, 8, 15) }
    let(:one_off) do
      { title: "Once", description: "", start_time: Time.utc(2027, 3, 9, 14), end_time: Time.utc(2027, 3, 9, 15) }
    end

    it "says it saved when the occurrence is still in the series" do
      expect(series.split_out_occurrence!(opened, opened: opened, **one_off)).to be(true)
      expect(series.reload.recurrence_rule).to eq("#{rule}\nEXDATE:20270308T150000Z")
    end

    it "saves nothing when it was taken out since the series was loaded" do
      series
      described_class.find(series.id).update!(recurrence_rule: "#{rule}\nEXDATE:20270308T150000Z")

      expect(series.split_out_occurrence!(opened, opened: opened, **one_off)).to be(false)
      expect(described_class.count).to eq(1)
      expect(series.reload.recurrence_rule).to eq("#{rule}\nEXDATE:20270308T150000Z")
    end
  end
end

RSpec.describe StaffUnavailability, ".absences_during", type: :model do
  let(:zone) { RecurrenceRule::ZONE }
  let(:ann) { create(:user, :staff) }
  let(:bob) { create(:user, :staff) }

  def busy(user, from, to)
    create(:staff_unavailability, user: user,
                                  start_time: zone.local(2027, 3, 15, from), end_time: zone.local(2027, 3, 15, to))
  end

  def occurrence(from, to, day: 15)
    starts_at, ends_at = [from, to].map { |hour| zone.local(2027, 3, day, hour) }
    RecurringSeries::Occurrence.new(starts_at: starts_at, ends_at: ends_at, all_day: false, entry: nil)
  end

  # The planned occurrences each busy user is unavailable for.
  def clashes(users, planned)
    described_class.absences_during(users, planned).transform_values { |absences| absences.clashing(planned) }
  end

  it "is, by user, the planned occurrences that overlap one of their unavailabilities" do
    busy(ann, 9, 10)
    busy(ann, 13, 14)
    busy(bob, 17, 18)
    planned = [occurrence(9, 11), occurrence(12, 13), occurrence(13, 14), occurrence(9, 10, day: 16)]

    expect(clashes([ann.id, bob.id], planned)).to eq(ann.id => [planned[0], planned[2]], bob.id => [])
  end

  it "looks as far as the last planned occurrence, and does not count one that only touches" do
    busy(bob, 15, 16)
    planned = [occurrence(9, 10), occurrence(15, 17)]

    expect(clashes([bob], planned)).to eq(bob.id => [planned[1]])
    expect(clashes([bob], [occurrence(14, 15), occurrence(16, 17)])).to eq(bob.id => [])
  end

  it "reaches back to an occurrence two hours longer than the series, on the night the clocks go back" do
    first_entered = { start_time: zone.local(2027, 3, 14, 0), end_time: zone.local(2027, 3, 14, 8) }
    create(:staff_unavailability, user: ann, recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=SU", **first_entered)
    starts_at, ends_at = [[7, 30], [9, 0]].map { |time| zone.local(2027, 11, 7, *time) }
    planned = RecurringSeries::Occurrence.new(starts_at: starts_at, ends_at: ends_at, all_day: false, entry: nil)

    expect(clashes([ann.id], [planned])).to eq(ann.id => [planned])
  end

  it "is empty without planned occurrences or without anyone busy" do
    busy(ann, 9, 10)

    expect(described_class.absences_during([ann.id], [])).to eq({})
    expect(described_class.absences_during([bob.id], [occurrence(9, 10)])).to eq({})
  end
end

RSpec.describe StaffUnavailability, "#start_time_must_be_before_end_time", type: :model,
  mutant_expression: "ScheduleValidations#start_time_must_be_before_end_time" do
  it "says nothing about the order when either time is missing, which is reported as missing instead" do
    [[nil, Time.utc(2027, 3, 1, 15)], [Time.utc(2027, 3, 1, 15), nil], [nil, nil]].each do |start_time, end_time|
      record = build(:staff_unavailability, start_time: start_time, end_time: end_time)
      record.valid?
      expect(record.errors.details[:start_time]).not_to include(error: :before_end_time), [start_time, end_time].inspect
    end
  end
end

RSpec.describe StaffUnavailability, "the repeat its rows carry for the dialog", type: :model,
                                    mutant_expression: "Reschedulable#dialog_repeat" do
  it "is read from the stored rule" do
    start = RecurrenceRule::ZONE.local(2027, 3, 15, 10)
    entry = create(:staff_unavailability, user: create(:user, :staff), start_time: start, end_time: start + 1.hour,
                                          recurrence_rule: "DTSTART:20270315T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO")

    row = entry.feed_rows(CalendarWindow.new(start, start + 1.day), { extendedProps: {} }).sole

    expect(row.dig(:extendedProps, :series)).to eq(frequency: "WEEKLY", weekdays: ["MO"], until: nil)
  end
end
