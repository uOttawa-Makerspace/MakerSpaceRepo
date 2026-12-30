# What a calendar dialog's save or delete does to an entry, under its row lock. The dialog's fields are Toronto wall-
# clock times, so when they are as the dialog filled them (`keep`) the stored instants stay: a field cannot say which
# 01:30 of the night the clocks go back it is, or how long an occurrence there lasts.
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

  # Saves what a dialog posted, under the row's lock, writing only what differs from this copy, so another save's
  # changes stay. Without a :recurrence_rule the stored repeat stays. Yields inside the transaction; a refusal raises
  # RecordInvalid. `opened` is the day the dialog was opened on; `series` is "Update all events". False, and nothing
  # saved, when the entry is not what the dialog showed any more.
  def update_from_dialog!(attributes, opened: nil, series: false)
    transaction do
      held = self.class.lock.find(id)
      next false unless held.takes_save?(opened, attributes[:recurrence_rule], series: series)

      take_stored_draft(held)
      attributes = with_stored_repeat(held, attributes)
      update!(attributes)
      refuse_stored_times_out_of_order!
      yield if block_given?
      true
    end
  end

  # Takes one day, or it and all after it, out of the series (change: a RecurrenceRule edit, :without_occurrence or
  # :ending_before) at the occurrence starting at `start`, saving `attributes` with it. The rule is read under the
  # row's lock, so a cut made since this copy was loaded is not written over. False, and nothing saved, when the series
  # has no such occurrence, or is no series any more. A cut that leaves no day destroys the series: ask `destroyed?`.
  def cut_series!(change, start, **attributes)
    with_lock do
      occurrence = recurrence_rule.present? && occurrence_opened_at(start)
      next false unless occurrence

      rule = RecurrenceRule.new(recurrence_rule, start_time).public_send(change, occurrence.starts_at)
      shorten_or_destroy!(rule, **attributes)
    end
  end

  # Destroys the entry under its row lock, so that what the caller reads of it afterwards is as it was stored. `opened`
  # as in update_from_dialog!. False, and nothing deleted, when the entry is not on that day alone any more.
  def destroy_from_dialog!(opened: nil)
    with_lock do
      next false unless single_on?(opened)

      destroy!
      true
    end
  end

  protected

  # Whether the entry is still what the dialog showed, so that its save may be written: a single entry on the day
  # opened, or for "Update all events" a `series`.
  def takes_save?(day, repeat, series:) = series ? takes_series_save?(day, repeat) : single_on?(day)

  # Whether the entry is still a single one on the day a dialog was opened on; true when no day is given.
  def single_on?(day) = day.nil? || (recurrence_rule.blank? && occurs_at?(day))

  private

  # A series still has to have the day opened, at that time, when one is given. An entry made single since keeps to its
  # own clock time, and `repeat`, a rule to store, does not make it a series again.
  def takes_series_save?(day, repeat)
    return repeat.blank? && (day.nil? || clock_time(start_time) == clock_time(day)) if recurrence_rule.blank?

    day.nil? || occurs_at?(day)
  end

  # The attributes of a save without a repeat, with what it writes of the stored one.
  def with_stored_repeat(held, attributes)
    return attributes if attributes.key?(:recurrence_rule)

    take_stored_repeat(held)
    attributes.merge(repeat_moved_to(attributes.fetch(:start_time, start_time), held))
  end

  # Only an event has a draft state to read.
  def take_stored_draft(_held) = nil

  # The stored repeat, read into this copy and so not written back.
  def take_stored_repeat(held)
    self.recurrence_rule = held.recurrence_rule
    clear_attribute_changes([:recurrence_rule])
  end

  # What a save that moves the start to `start` writes of the stored repeat: it, at the new clock time.
  def repeat_moved_to(start, held)
    return {} if start == start_time || held.recurrence_rule.blank?

    { recurrence_rule: RecurrenceRule.new(held.recurrence_rule, held.start_time).moved_to(start) }
  end

  # A save writes only the times it changed, so with another save's the stored entry could end before it starts.
  def refuse_stored_times_out_of_order!
    from, to = self.class.where(id: id).pick(:start_time, :end_time)
    return if from < to

    errors.add(:base, I18n.t("errors.calendar.times_changed"))
    raise ActiveRecord::RecordInvalid, self
  end

  # Writes a series' rule with fewer days. One that leaves no day takes the whole series with it, as "All events" does.
  def shorten_or_destroy!(rule, **attributes)
    leaves_a_day?(rule) ? update!(recurrence_rule: rule, **attributes) : destroy!
    true
  end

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

  # Asked under the row's lock: whether it is still a series with the day a dialog was opened on. A page that named
  # none is taken at its word.
  def repeats_on?(day) = recurrence_rule.present? && (day.nil? || occurs_at?(day))

  def occurs_at?(instant) = occurrence_opened_at(instant).present?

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
