# frozen_string_literal: true

require "rails_helper"

# What the writes of a calendar dialog leave stored, asked of the models themselves. Monday 5 April 2027, 10:00 to
# 11:00 Toronto time, weekly for four weeks where the entry repeats.
module ReschedulableEntries
  RULE = "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4"

  def at(day, hour, minute = 0) = Time.utc(2027, 4, day, hour, minute)

  def entry(**attributes)
    create(:staff_unavailability, title: "Kept", start_time: at(5, 14), end_time: at(5, 15), **attributes)
  end

  def series(**attributes) = entry(recurrence_rule: RULE, **attributes)

  def stored(record) = record.class.uncached { record.class.find(record.id) }
end

RSpec.describe Reschedulable, "#update_from_dialog!",
               mutant_expression: ["Reschedulable#update_from_dialog!", "Reschedulable#takes_save?",
                                   "Reschedulable#take_stored", "Reschedulable#keeping_stored_repeat",
                                   "Reschedulable#refuse_stored_times_out_of_order!", "Reschedulable#single_on?",
                                   "Reschedulable#repeats_on?", "Reschedulable#write_over"] do
  include ReschedulableEntries

  let(:rule) { ReschedulableEntries::RULE }

  def expect_refused(record, saved)
    expect(saved).to be(false)
    expect(stored(record)).to have_attributes(title: "Kept")
  end

  describe "from the dialog of a single entry" do
    it "saves with no day named, and may make the entry repeat" do
      single = entry

      expect(single.update_from_dialog!({ title: "New", recurrence_rule: rule })).to be(true)
      expect(stored(single)).to have_attributes(title: "New", recurrence_rule: rule)
    end

    it "saves on the day it was opened on" do
      single = entry

      expect(single.update_from_dialog!({ title: "New" }, opened: at(5, 14))).to be(true)
      expect(stored(single).title).to eq("New")
    end

    it "saves nothing for another day" do
      single = entry

      expect_refused(single, single.update_from_dialog!({ title: "New" }, opened: at(12, 14)))
    end

    it "saves nothing once the entry is a series, even on a day of it" do
      repeating = series

      expect_refused(repeating, repeating.update_from_dialog!({ title: "New" }, opened: at(5, 14)))
    end
  end

  describe "from a copy loaded before another save" do
    it "asks of the stored entry whether it is still a single one" do
      single = entry
      copy = stored(single)
      single.update!(recurrence_rule: rule)

      expect_refused(single, copy.update_from_dialog!({ title: "New" }, opened: at(5, 14)))
    end

    it "judges the save as what the event is now, a draft unpublished since or a published one" do
      event = create(:event, draft: false, event_type: "meeting", start_time: at(5, 14), end_time: at(5, 15))
      copy = stored(event)
      event.update_columns(draft: true)

      # a draft may be a training with no training chosen yet
      expect(copy.update_from_dialog!({ event_type: "training" })).to be(true)
      expect(stored(event)).to have_attributes(event_type: "training", draft: true)
    end
  end

  describe "for all events of a series" do
    it "saves on a day the series has, with a repeat to store" do
      repeating = series
      longer = rule.sub("COUNT=4", "COUNT=6")

      saved = repeating.update_from_dialog!({ title: "New", recurrence_rule: longer }, opened: at(12, 14), series: true)

      expect(saved).to be(true)
      expect(stored(repeating)).to have_attributes(title: "New", recurrence_rule: longer)
    end

    it "saves with no day named" do
      repeating = series

      expect(repeating.update_from_dialog!({ title: "New" }, series: true)).to be(true)
      expect(stored(repeating)).to have_attributes(title: "New", recurrence_rule: rule)
    end

    it "saves nothing for a day the series does not have" do
      repeating = series

      expect_refused(repeating, repeating.update_from_dialog!({ title: "New" }, opened: at(13, 14), series: true))
    end
  end

  describe "for all events of an entry that repeats no more" do
    it "saves at the same clock time, whatever the date" do
      single = entry

      expect(single.update_from_dialog!({ title: "New" }, opened: at(19, 14), series: true)).to be(true)
      expect(stored(single)).to have_attributes(title: "New", recurrence_rule: nil)
    end

    it "saves with no day named and no repeat to store" do
      single = entry

      expect(single.update_from_dialog!({ title: "New", recurrence_rule: nil }, series: true)).to be(true)
      expect(stored(single)).to have_attributes(title: "New", recurrence_rule: nil)
    end

    it "saves nothing at another clock time" do
      single = entry

      expect_refused(single, single.update_from_dialog!({ title: "New" }, opened: at(19, 18), series: true))
    end

    it "saves nothing with a repeat, which would make it a series again" do
      single = entry

      expect_refused(single, single.update_from_dialog!({ title: "New", recurrence_rule: rule }, series: true))
      expect(stored(single).recurrence_rule).to be_nil
    end

    it "takes a stored empty repeat for none" do
      single = entry
      single.update_columns(recurrence_rule: "")

      expect(single.update_from_dialog!({ title: "New" }, series: true)).to be(true)
      expect(stored(single).title).to eq("New")
    end
  end

  describe "the stored repeat" do
    it "moves to the new clock time when the save names none" do
      repeating = series

      repeating.update_from_dialog!({ start_time: at(5, 15), end_time: at(5, 16) }, series: true)

      expect(stored(repeating).recurrence_rule).to eq(rule.sub("T100000", "T110000"))
    end

    it "is replaced by the posted one, also when the start moves" do
      repeating = series
      posted = "DTSTART;TZID=America/Toronto:20270405T110000\nRRULE:FREQ=DAILY;COUNT=2"

      repeating.update_from_dialog!({ start_time: at(5, 15), end_time: at(5, 16), recurrence_rule: posted },
                                    series: true)

      expect(stored(repeating).recurrence_rule).to eq(posted)
    end

    it "stays none for a single entry that moves" do
      single = entry

      single.update_from_dialog!({ start_time: at(6, 15), end_time: at(6, 16) })

      expect(stored(single)).to have_attributes(start_time: at(6, 15), recurrence_rule: nil)
    end

    it "moves from the clock time it has now, not from the one the dialog's copy read" do
      repeating = series
      copy = stored(repeating)
      at_eleven = "#{rule.sub('T100000', 'T110000')}\nEXDATE:20270412T150000Z"
      repeating.update!(start_time: at(5, 15), end_time: at(5, 16), recurrence_rule: at_eleven)

      copy.update_from_dialog!({ start_time: at(5, 16), end_time: at(5, 17) }, series: true)

      expect(stored(repeating).recurrence_rule)
        .to eq("#{rule.sub('T100000', 'T120000')}\nEXDATE:20270412T160000Z")
    end

    it "is not checked again when another save wrote one that no longer validates" do
      repeating = series
      copy = stored(repeating)
      hourly = "DTSTART:20270405T140000Z\nRRULE:FREQ=HOURLY;COUNT=3"
      repeating.update_columns(recurrence_rule: hourly)

      expect(copy.update_from_dialog!({ title: "New" }, series: true)).to be(true)
      expect(stored(repeating)).to have_attributes(title: "New", recurrence_rule: hourly)
    end
  end

  it "refuses times that only together with another save's end before they start, and keeps nothing" do
    entry(title: "Another")
    single = entry
    copy = stored(single)
    single.update!(end_time: at(5, 14, 30))

    expect { copy.update_from_dialog!({ title: "New", start_time: at(5, 14, 45) }, opened: at(5, 14)) }
      .to raise_error(ActiveRecord::RecordInvalid) { |error|
            expect(error.record.errors[:base]).to eq([I18n.t("errors.calendar.times_changed")])
          }
    expect(stored(single)).to have_attributes(title: "Kept", start_time: at(5, 14), end_time: at(5, 14, 30))
  end

  describe "the block" do
    it "runs with the entry saved, and a refusal in it keeps nothing" do
      single = entry
      seen = nil

      expect do
        single.update_from_dialog!({ title: "New" }) do
          seen = stored(single).title
          raise ActiveRecord::RecordInvalid, single
        end
      end.to raise_error(ActiveRecord::RecordInvalid)

      expect([seen, stored(single).title]).to eq(%w[New Kept])
    end

    it "does not run for a save that is refused" do
      ran = false

      entry.update_from_dialog!({ title: "New" }, opened: at(12, 14)) { ran = true }

      expect(ran).to be(false)
    end
  end
end

RSpec.describe Reschedulable, "#cut_series!",
               mutant_expression: ["Reschedulable#cut_series!", "Reschedulable#cut_at!",
                                   "Reschedulable#shorten_or_destroy!"] do
  include ReschedulableEntries

  let(:rule) { ReschedulableEntries::RULE }

  def expect_not_cut(record, result)
    expect(result).to be(false)
    expect(stored(record).attributes).to include(record.class.find(record.id).attributes.slice("recurrence_rule"))
  end

  it "takes one day out of the series and saves what is given with it" do
    repeating = series

    expect(repeating.cut_series!(:without_occurrence, at(12, 14), title: "Cut")).to be(true)

    expect(stored(repeating)).to have_attributes(title: "Cut", recurrence_rule: "#{rule}\nEXDATE:20270412T140000Z")
  end

  it "ends the series before the day" do
    repeating = series

    expect(repeating.cut_series!(:ending_before, at(19, 14))).to be(true)

    expect(stored(repeating).recurrence_rule)
      .to eq("#{rule.sub(';COUNT=4', '')};UNTIL=20270419T035959Z")
  end

  it "cuts a series stored without a start line from the entry's own start" do
    repeating = series(recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO")

    repeating.cut_series!(:ending_before, at(19, 14))

    expect(stored(repeating).recurrence_rule)
      .to eq("DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270419T035959Z")
  end

  it "keeps a cut made since this copy was loaded" do
    repeating = series
    copy = stored(repeating)
    repeating.cut_series!(:without_occurrence, at(12, 14))

    copy.cut_series!(:without_occurrence, at(19, 14))

    expect(stored(repeating).recurrence_rule)
      .to eq("#{rule}\nEXDATE:20270419T140000Z\nEXDATE:20270412T140000Z")
  end

  it "destroys a series that is left with no day" do
    repeating = series

    expect(repeating.cut_series!(:ending_before, at(5, 14))).to be(true)

    expect(repeating).to be_destroyed
    expect(StaffUnavailability.exists?(repeating.id)).to be(false)
  end

  it "cuts nothing for a day the series does not have" do
    repeating = series

    expect(repeating.cut_series!(:without_occurrence, at(13, 14))).to be(false)
    expect(stored(repeating).recurrence_rule).to eq(rule)
  end

  it "cuts nothing of an entry that does not repeat" do
    [nil, ""].each do |none|
      single = entry
      single.update_columns(recurrence_rule: none)

      expect(single.cut_series!(:without_occurrence, at(5, 14))).to be(false)
      expect(stored(single).recurrence_rule).to eq(none)
    end
  end

  it "cuts nothing of a series that was made a single entry since this copy was loaded" do
    repeating = series
    copy = stored(repeating)
    repeating.update!(recurrence_rule: nil)

    expect(copy.cut_series!(:ending_before, at(5, 14))).to be(false)
    expect(StaffUnavailability.exists?(repeating.id)).to be(true)
  end
end

RSpec.describe Reschedulable, "#destroy_from_dialog!",
               mutant_expression: ["Reschedulable#destroy_from_dialog!", "Reschedulable#single_on?"] do
  include ReschedulableEntries

  def expect_destroyed(record, result)
    expect(result).to be(true)
    expect(record.class.exists?(record.id)).to be(false)
  end

  def expect_kept(record, result)
    expect(result).to be(false)
    expect(record.class.exists?(record.id)).to be(true)
  end

  it "destroys the whole entry when no day is named, a series too" do
    [entry, series].each { |record| expect_destroyed(record, record.destroy_from_dialog!) }
  end

  it "destroys a single entry on the day it was opened on" do
    single = entry
    empty_repeat = entry
    empty_repeat.update_columns(recurrence_rule: "")

    [single, empty_repeat].each { |record| expect_destroyed(record, record.destroy_from_dialog!(opened: at(5, 14))) }
  end

  it "keeps a single entry for another day" do
    single = entry

    expect_kept(single, single.destroy_from_dialog!(opened: at(12, 14)))
  end

  it "keeps a series a day of which is named" do
    repeating = series

    expect_kept(repeating, repeating.destroy_from_dialog!(opened: at(5, 14)))
  end

  it "asks of the stored entry, not of the copy loaded before it was moved" do
    single = entry
    copy = stored(single)
    single.update!(start_time: at(5, 16), end_time: at(5, 17))

    expect_kept(single, copy.destroy_from_dialog!(opened: at(5, 14)))
  end
end

RSpec.describe Reschedulable, "#repeats_on?", mutant_expression: "Reschedulable#repeats_on?" do
  include ReschedulableEntries

  def split(record, opened: nil)
    record.split_out_occurrence!(at(12, 14), opened: opened, title: "Once", start_time: at(13, 14),
                                             end_time: at(13, 15))
  end

  it "splits a series on a day it has, or with no day named" do
    expect([split(series), split(series, opened: at(12, 14))]).to eq([true, true])
  end

  it "splits nothing for a day the series does not have, nor an entry that does not repeat" do
    empty_repeat = entry
    empty_repeat.update_columns(recurrence_rule: "")

    expect([split(series, opened: at(13, 14)), split(entry), split(empty_repeat)]).to eq([false, false, false])
    expect(StaffUnavailability.where(title: "Once")).to be_empty
  end
end
