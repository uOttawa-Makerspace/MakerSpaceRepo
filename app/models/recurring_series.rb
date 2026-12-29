# frozen_string_literal: true

# A repeating calendar entry, expanded into the occurrences that fall in a window. A stored series keeps its clock
# times on the nights the clocks change, so midnight to 8:00 is 7 or 9 real hours then; an imported one keeps its
# exact length (Imported). All-day series advance by calendar days. Exclusions are instants. Only
# #starts_between names the repeat library (the rrule gem), so the library can be swapped there.
#
# A series repeats a wall-clock time in the zone of its start (Toronto for stored records): a nonexistent time moves
# forward (02:30 on a spring-forward day is 03:30), a time in the repeated hour is listed once, at its first instant,
# and COUNT counts it once. A rule finer than daily is refused (UnsupportedRule): the validator has never allowed one,
# and none is stored.
class RecurringSeries
  ZONE = RecurrenceRule::ZONE
  SUB_DAILY = /FREQ=(SECONDLY|MINUTELY|HOURLY)/i
  # An UNTIL with no Z: a date, or a date and a time, and nothing after it.
  UNTIL_VALUE = /UNTIL=([^;]*)/i
  LOCAL_UNTIL = /UNTIL=(?<date>\d{8})(?<time>T\d{6})?(?=;|\z)/i
  # The only UNTIL values a rule may hold: a date, or a date and a time (seconds included) with or without Z.
  UNTIL_SHAPE = /\A\d{8}(?:T\d{6}Z?)?\z/i

  # A walk never goes on longer than this past where it starts (and never past the window): it bounds a rule that
  # never matches (a 30th of February), whatever window was asked for.
  MAX_YEARS = 100
  # How far back a walk must start to meet an occurrence that reaches into the window. An all-day one lasts at most
  # the day the clocks go back. A timed one can be two hours longer than the series: the series' own real length may
  # be an hour under its clock length (first entered on the March night), and an occurrence an hour over it (November).
  LONGEST_DAY = 25.hours
  CLOCK_SHIFT = 2.hours
  DAYS = ->(from, to) { (to.to_date - from.to_date).to_i }
  MONTHS = ->(from, to) { ((to.year - from.year) * 12) + to.month - from.month }
  # FREQ => the unit a period is counted in, how many units one period is, and how to count them between two times.
  PERIODS = { "DAILY" => [:days, 1, DAYS], "WEEKLY" => [:days, 7, DAYS],
              "MONTHLY" => [:months, 1, MONTHS], "YEARLY" => [:months, 12, MONTHS] }.freeze
  NO_SHIFT = [:days, 1, ->(*) { 0 }].freeze

  # What the repeat library needs of a part's value: without it, it fails with something other than its InvalidRRule,
  # some of it only once the walk is under way. A part not listed here it refuses itself or walks without failing.
  ANY_VALUE = ->(_value) { true }
  NUMBERS = ->(range) { ->(value) { value.split(",").all? { |item| range.cover?(item.to_i) } } }
  # A weekday, with or without its ordinal (2MO, -1FR), the ordinal no larger than `most`.
  WEEKDAY = /\A\s*[+-]?(?<ordinal>\d*)(?:SU|MO|TU|WE|TH|FR|SA)\s*\z/
  DAY_LIST = lambda do |most|
    ->(value) { value.split(",").all? { |item| (day = WEEKDAY.match(item)) && day[:ordinal].to_i <= most } }
  end
  PART_VALUES = {
    **%w[COUNT UNTIL BYMONTHDAY BYYEARDAY BYWEEKNO BYSETPOS].index_with(ANY_VALUE),
    "BYDAY" => DAY_LIST.call(53), "BYMONTH" => NUMBERS.call(1..12),
    "WKST" => ->(value) { RRule::WEEKDAYS.include?(value) },
    "BYHOUR" => NUMBERS.call(0..23), "BYMINUTE" => NUMBERS.call(0..59), "BYSECOND" => NUMBERS.call(0..59)
  }.freeze
  # A rule that counts its weekdays within a month: there the library fails on an ordinal no month can hold.
  WITHIN_A_MONTH = /FREQ=MONTHLY|FREQ=YEARLY.*BYMONTH=|BYMONTH=.*FREQ=YEARLY/
  MONTH_PART_VALUES = PART_VALUES.merge("BYDAY" => DAY_LIST.call(6)).freeze

  class UnsupportedRule < ArgumentError; end

  # What a stored rule that cannot be expanded raises: the repeat library's InvalidRRule (COUNT, INTERVAL, an unknown
  # FREQ) and UnsupportedRule (a rule finer than daily, an UNTIL or EXDATE that is not a date, or a part the library
  # cannot take). Anything else, an ArgumentError included, is a bug.
  UNREADABLE_RULE = [RRule::InvalidRRule, UnsupportedRule].freeze

  Occurrence = Data.define(:starts_at, :ends_at, :all_day, :entry) do # entry: its ImportedCalendar::Entry, if imported
    # The occurrence as a calendar page draws it: `row` with its start, end and all-day flag (Toronto times with their
    # offset, which keeps the second 01:30 of a fall-back night apart; dates if all-day), an id (`key`, with the start
    # added when `id_per_start`, so that each occurrence has its own) and its start as an instant, which the dialogs
    # post back to delete or replace it.
    def feed_row(key, row, id_per_start:)
      id = id_per_start ? "#{key}@#{starts_at.to_i}" : key
      row.merge(id: id, start: feed_time(starts_at), end: feed_time(ends_at), allDay: all_day,
                extendedProps: row[:extendedProps].merge(occurrenceStart: starts_at.utc.iso8601))
    end

    # Whether the two take some of the same time. An occurrence of no length (an imported event with no end, a
    # moment) overlaps nothing.
    def overlaps?(other) = (starts_at...ends_at).overlap?(other.starts_at...other.ends_at)

    private

    def feed_time(time)
      zoned = time.in_time_zone(ZONE)
      all_day ? zoned.to_date.iso8601 : zoned.iso8601
    end
  end
  Result = Data.define(:occurrences, :truncated)

  # An imported series: with a DTEND, iCalendar gives every occurrence the exact length of the first (RFC 5545,
  # 3.8.5.3), whatever the clocks do.
  class Imported < self
    private

    def end_of(start) = start.advance(@span)
  end

  # The end of an occurrence that starts at `start`, for a series that runs from `from` to `to`: the clock time of
  # `to`, as many days later. Where that is not after the start (2:30 to 3:30 on the night 2:30 is skipped, a start at
  # the second 1:30), the real length.
  def self.end_at_clock_time(start, from, to)
    first, last = [from, to].map { |time| time.in_time_zone(start.time_zone) }
    ends = at_clock_of(last, start.to_date + (last.to_date - first.to_date))
    ends > start ? ends : start + (last - first)
  end

  # The clock time of `time` on `date`, in its zone.
  def self.at_clock_of(time, date) = time.time_zone.local(date.year, date.month, date.day, time.hour, time.min, time.sec)
  private_class_method :at_clock_of

  # `record` is an Event or StaffUnavailability. `rule: nil` is its own times, once.
  def self.for_record(record, rule: record.recurrence_rule)
    new(rule: rule, starts_at: record.start_time.in_time_zone(ZONE), ends_at: record.end_time)
  end

  # An imported (ICS) event: its repeat rule as the file wrote it (UNTIL as given, UTC or a date), and the instants
  # left out of it: its exception dates and the original instants of its modified instances (RECURRENCE-ID),
  # which are listed on their own. `starts_at` and `ends_at` are the event's, in its zone. A date exception date is
  # midnight in the series zone.
  def self.from_ics(master, overrides, starts_at:, ends_at:)
    zone = starts_at.time_zone
    values = master.exdate.flat_map { |exdate| exdate.is_a?(Icalendar::Values::Helpers::Array) ? exdate.value : [exdate] }
    values += overrides.map(&:recurrence_id)
    left_out = values.filter_map { |value| ImportedCalendar.time_of(value, zone) }.uniq
    lines = ["RRULE:#{master.rrule.first.value_ical}"] + left_out.map { |time| "EXDATE:#{time.utc.strftime(RecurrenceRule::STAMP)}" }
    Imported.new(rule: lines.join("\n"), starts_at: starts_at, ends_at: ends_at)
  end

  attr_reader :rule

  # `starts_at` is a TimeWithZone; the series repeats the wall time of its zone.
  # Exclusions are the rule's own EXDATE lines, read as instants.
  def initialize(rule:, starts_at:, ends_at:)
    finer = rule.to_s[SUB_DAILY, 1]
    raise UnsupportedRule, "repeat rules finer than daily are not supported: #{finer}" if finer

    @rule = rule
    @starts_at = starts_at
    @zone = starts_at.time_zone
    @excluded = reading_dates { RecurrenceRule.exdate_instants(rule) }
    measure(ends_at.in_time_zone(@zone))
    # The gem repeats wall times and resolves the second of two equal ones to the first instant.
    @gem_start = @zone.local(*starts_at.to_a[0, 6].reverse)
  end

  # Occurrences that start in the window, a Range of instants (the /api/v1 and staff app contract).
  def occurrences_starting_in(window, limit:)
    collect(starts_between(window.begin, window.end), limit)
  end

  # Occurrences that overlap the window (a CalendarWindow), each carrying `entry`; a series with no rule is its one
  # occurrence. The walk starts one occurrence length before the window (LONGEST_DAY, CLOCK_SHIFT).
  def occurrences_in(window, entry: nil)
    reach = @all_day ? LONGEST_DAY : @span.fetch(:seconds) + CLOCK_SHIFT
    starts = @rule.blank? ? [@starts_at] : starts_between(window.from - reach, window.to)
    starts.map { |start| occurrence_at(start, entry) }.select { |occurrence| window.overlaps?(occurrence.starts_at, occurrence.ends_at) }.to_a
  end

  # The first occurrence the rule makes from the series start on, an excluded one included: where an iCalendar copy
  # of the series must start, since iCalendar counts its start as an occurrence even when the rule does not make it
  # (a series moved to another weekday keeps its old start date). Nil when the rule makes none. It has the series'
  # exact length, which iCalendar then gives every occurrence of the copy.
  def first_occurrence
    start = starts_between(@starts_at, @starts_at.advance(years: MAX_YEARS), Set.new).first
    start && occurrence_at(start, nil).with(ends_at: start.advance(@span))
  end

  # Whether no occurrence, an excluded one included, starts at or after `time`: the rule's own end (UNTIL or COUNT)
  # comes before it.
  def ended_before?(time) = starts_between(time, time.advance(years: MAX_YEARS), Set.new).first.nil?

  # Whether the series has an occurrence at all, its exclusions taken out.
  def any_occurrence? = starts_between(@starts_at, @starts_at.advance(years: MAX_YEARS)).first.present?

  # Raises UNREADABLE_RULE when the series cannot be expanded: #new reads the exclusions, and a walk set up here but
  # not taken reads the rest, as an expansion does.
  def check_readable
    starts_between(@starts_at, @starts_at)
    nil
  end

  private

  # What a start needs to become an occurrence: all-day or not, and how far it reaches.
  def measure(ends_at)
    @ends_at = ends_at
    @all_day = CalendarTime.all_day?(@starts_at, ends_at)
    @span = @all_day ? { days: 1 } : { seconds: ends_at - @starts_at }
  end

  def collect(starts, limit)
    found = starts.first(limit + 1).map { |start| occurrence_at(start, nil) }
    Result.new(occurrences: found.first(limit), truncated: found.size > limit)
  end

  def occurrence_at(start, entry)
    Occurrence.new(starts_at: start, ends_at: end_of(start), all_day: @all_day, entry: entry)
  end

  # A stored series keeps its clock times. Its own first occurrence has its own end, which the clock face could mistake
  # for the other 1:30.
  def end_of(start) = start == @starts_at ? @ends_at : self.class.end_at_clock_time(start, @starts_at, @ends_at)

  # The only method that reaches the repeat library. Lazy: the caller's
  # first(limit + 1) stops the walk. The gem takes COUNT from its start, so the
  # series start is the gem's; only a series that starts at the second 01:30 of a
  # fall-back night needs the explicit mapping below, because the gem resolves
  # that wall time to the first instant and would otherwise drop the start.
  def starts_between(from, to, excluded = @excluded)
    body = rule_body
    start = walk_start(from, body)
    rule = RRule::Rule.new(body, dtstart: start, tzid: @zone.tzinfo.name, max_year: [start.year + MAX_YEARS, to.year + 1].min)
    rule.each(floor_date: from + (@gem_start - @starts_at)).lazy
        .take_while { |time| time <= to }
        .map { |time| time == @gem_start ? @starts_at : time.in_time_zone(@zone) }
        .select { |time| time >= from && !excluded.include?(time.to_i) }
  end

  # Where the gem starts walking: the series start with COUNT (the count is taken from it). Without, the
  # start moves forward by whole periods in the series zone to a little before `from` (same wall time and
  # phase, so the same occurrences); a start the move cannot keep (the 31st, a skipped time) goes back a period.
  def walk_start(from, body)
    unit, size, elapsed = PERIODS.fetch(body[/FREQ=(\w+)/i, 1].to_s.upcase, NO_SHIFT)
    step = size * [body[/INTERVAL=(\d+)/i, 1].to_i, 1].max
    periods = body.match?(/COUNT=/i) ? 0 : (elapsed.call(@gem_start, from) / step) - 1
    periods.downto(1) do |count|
      shifted = @gem_start.advance(unit => count * step)
      return shifted if shifted.advance(unit => -count * step) == @gem_start
    end
    @gem_start
  end

  # The bare rule body, with a UNTIL that has no Z read in the series zone: a date
  # means the end of that day, a time is wall time. An UNTIL that is not a date is refused here, not in the library.
  def rule_body
    body = RecurrenceRule.rule_body(@rule).sub(LOCAL_UNTIL) do
      match = Regexp.last_match
      "UNTIL=#{reading_dates { @zone.parse("#{match[:date]}#{match[:time] || 'T235959'}") }.utc.strftime(RecurrenceRule::STAMP)}"
    end
    check_until(body)
    check_parts(body)
    body
  end

  def check_parts(body)
    values = body.match?(WITHIN_A_MONTH) ? MONTH_PART_VALUES : PART_VALUES
    part = body.split(";").find { |candidate| unreadable_part?(candidate, values) } or return
    raise UnsupportedRule, "the repeat rule has a part that cannot be read: #{part}"
  end

  def unreadable_part?(part, values)
    name, value = part.split("=")
    readable = values[name]
    readable && !(value && readable.call(value))
  end

  # An UNTIL the library would read loosely (a time with no seconds, a Z after a date) is as unreadable as one it
  # rejects.
  def check_until(body)
    value = body[UNTIL_VALUE, 1] or return
    reading_dates do
      Time.parse(value).utc
      raise ArgumentError, "UNTIL=#{value} is not a date or a date and time" unless value.match?(UNTIL_SHAPE)
    end
  end

  # Stored dates are read here; one that is not a date is an UnsupportedRule, so an ArgumentError raised anywhere else
  # in an expansion stays what it is: a bug.
  def reading_dates
    yield
  rescue ArgumentError => e
    raise UnsupportedRule, "the repeat rule has a date that cannot be read: #{e.message}"
  end
end
