# frozen_string_literal: true

# The span of time a calendar page asks a feed for: FullCalendar's `start` and `end` params. A time with an offset
# is that instant, a time without one is Toronto wall time, and a date alone is Toronto midnight. A window is at
# most Event::MAX_FEED_RANGE long.
#
# What a window keeps: a one-off that overlaps it (an end at its start included), and every series that starts
# before its end, whose occurrences the feed then works out (RecurringSeries#occurrences_in).
class CalendarWindow
  # Its message is the answer shown to the caller.
  class Invalid < StandardError; end

  attr_reader :from, :to

  # The window of the request, or nil when it has neither param, for a feed that then chooses one itself.
  def self.from_params(params)
    bounded(params) unless params[:start].blank? && params[:end].blank?
  end

  # The window of a feed that needs one: both params are required.
  def self.bounded(params) = new(parse(params[:start]), parse(params[:end]))

  # The time, or nil when the value is not one.
  def self.parse(value)
    RecurrenceRule::ZONE.parse(value.to_s)
  rescue ArgumentError
    nil
  end

  def initialize(from, to)
    raise Invalid, I18n.t("errors.calendar.window_invalid") unless from && to && from <= to
    raise Invalid, I18n.t("errors.calendar.window_too_long", days: Event::MAX_FEED_RANGE.in_days.to_i) if Event.feed_range_too_long?(from, to)

    @from = from
    @to = to
  end

  # The starts a page showing `from` to `to` draws as its own: like the window, they end before `to`. What acts on
  # "the shown range" (publishing and deleting drafts) takes these.
  def self.starts(from, to) = from...to

  # The Toronto week (Sunday to Sunday) that holds `time`.
  def self.week_of(time)
    sunday = time.in_time_zone(RecurrenceRule::ZONE).beginning_of_week(:sunday)
    new(sunday, sunday + 1.week)
  end

  # The events or unavailabilities of `relation` the window keeps.
  def records(relation)
    table = relation.arel_table
    relation.where(table[:start_time].lt(to)).where(table[:end_time].gteq(from).or(table[:recurrence_rule].not_eq("")))
  end

  # A moment (an end at its start) at the window's start is kept.
  def overlaps?(starts_at, ends_at)
    starts_at < to && ends_at >= from
  end
end
