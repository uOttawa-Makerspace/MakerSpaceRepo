# What an edit from a calendar dialog does to a record's times. The dialog's fields are Toronto wall-clock times, so
# when they are as the dialog filled them (`keep`) the stored instants stay: a field cannot say which 01:30 of the
# night the clocks go back it is, or how long an occurrence there lasts.
module Reschedulable
  # The start and end after an edit: its own when `keep`, else the posted ones; for "update all" on a `series`, its
  # own start date at the posted clock times.
  def times_after_update(posted_start, posted_end, keep:, series: false)
    return [start_time, end_time] if keep
    return [posted_start, posted_end] unless series

    start = on_date_at_clock_time(start_time, posted_start)
    [start, series_end(start, posted_start, posted_end)]
  end

  # For "update this" on a series: the instant to exclude, and the start and end of the one-off that replaces it,
  # which are those of the excluded occurrence when `keep`, else the posted times. `opened` is the start of the
  # occurrence the dialog was opened on; the answer is nil when the series has no such occurrence (any more).
  #
  # A page opened before the dialog posted `opened` sends none (kept for one release): the occurrence is then the one
  # nearest the posted start when `keep` (the dialog's wall-clock fields name it only to the hour), and otherwise the
  # posted date at the series' clock time.
  def occurrence_after_update(posted_start, posted_end, keep:, opened: nil)
    occurrence = opened ? occurrence_opened_at(opened) : keep && occurrence_near(posted_start)
    return replacing(occurrence, posted_start, posted_end, keep: keep) if occurrence

    [on_date_at_clock_time(posted_start, start_time), posted_start, posted_end] unless opened
  end

  private

  # The end of a series that now starts at `start`: at the posted end's clock time. A start the series' first date
  # skips (2:15 on 14 March) has moved on an hour, so the end then keeps the posted length.
  def series_end(start, posted_start, posted_end)
    return start + (posted_end - posted_start) unless clock_time(start) == clock_time(posted_start)

    RecurringSeries.end_at_clock_time(start, posted_start, posted_end)
  end

  def clock_time(instant) = instant.in_time_zone(RecurrenceRule::ZONE).strftime("%T")

  def replacing(occurrence, posted_start, posted_end, keep:)
    times = keep ? [occurrence.starts_at, occurrence.ends_at] : [posted_start, posted_end]
    [occurrence.starts_at, *times]
  end

  # For the split, which asks under the row's lock: whether the occurrence the dialog was opened on has left the
  # series. False for a page that named none.
  def occurrence_gone?(opened) = opened && !occurrence_opened_at(opened)

  # The series' repeat as the feeds send it for the dialog. It is read from the rule alone, so no start is given.
  def dialog_repeat = RecurrenceRule.new(recurrence_rule, nil).dialog_fields

  # An appended exclusion reads nothing of the series' start, so none is given.
  def rule_without(excluded) = RecurrenceRule.new(recurrence_rule, nil).appending_exdate(excluded)

  # The occurrence that starts at `instant`, or nil. A page drawn before the server sent the occurrences (still open
  # across that deploy) names one in the repeated hour by its first instant, even where the series starts at the second,
  # so the two are compared as Toronto wall-clock times.
  # A stored rule that cannot be expanded answers with `instant` itself: the save then refuses the rule, or, when only
  # an exclusion cannot be read, takes that instant out.
  def occurrence_opened_at(instant)
    nearest = occurrence_near(instant)
    nearest if nearest && wall_clock(nearest.starts_at) == wall_clock(instant)
  rescue *RecurringSeries::UNREADABLE_RULE
    ends_at = RecurringSeries.end_at_clock_time(instant.in_time_zone(RecurrenceRule::ZONE), start_time, end_time)
    RecurringSeries::Occurrence.new(starts_at: instant, ends_at: ends_at, all_day: nil, entry: nil)
  end

  def occurrence_near(instant)
    window = CalendarWindow.new(instant - 1.day, instant + 1.day)
    RecurringSeries.for_record(self).occurrences_in(window).min_by { |occurrence| (occurrence.starts_at - instant).abs }
  end

  def wall_clock(instant) = instant.in_time_zone(RecurrenceRule::ZONE).strftime(RecurrenceRule::WALL_STAMP)

  # The date of `date` at the clock time of `clock`, both read in Toronto time (a series keeps its Toronto clock time
  # across clock changes and late evenings, which are already the next day in UTC).
  def on_date_at_clock_time(date, clock)
    time = clock.in_time_zone(RecurrenceRule::ZONE)
    date.in_time_zone(RecurrenceRule::ZONE).change(hour: time.hour, min: time.min, sec: time.sec)
  end
end
