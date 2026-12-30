# frozen_string_literal: true

# The stored repeat rule of a calendar event or staff unavailability: iCalendar
# lines (an optional DTSTART, the RRULE, then any EXDATE lines). The start is
# either a UTC stamp (DTSTART:20270310T150000Z) or a Toronto wall-clock time
# (DTSTART;TZID=America/Toronto:20270310T100000); both are read the same way,
# and edits write the Toronto form. UNTIL and EXDATE are UTC stamps. The admin
# calendar and the staff unavailabilities page edit a series the same way;
# each edit returns the new rule text.
class RecurrenceRule
  STAMP = "%Y%m%dT%H%M%SZ"
  WALL_STAMP = "%Y%m%dT%H%M%S"
  ZONE = ActiveSupport::TimeZone["America/Toronto"]
  EXDATE_VALUE = /\A\d{8}(T\d{6}Z?)?\z/
  START_VALUE = /\A\d{8}T\d{6}Z?\z/
  WEEKDAYS = %w[MO TU WE TH FR SA SU].freeze

  # The instant of a DTSTART line, or nil when it has none or cannot be read
  # (readers then fall back to the series start).
  def self.start_of(line)
    parse_start(line)
  rescue ArgumentError
    nil
  end

  # False when the line has a stamp or zone that start_of cannot read.
  def self.readable_start?(line)
    parse_start(line)
    true
  rescue ArgumentError
    false
  end

  # A stamp ending in Z is UTC; one without is wall-clock time in its TZID, or
  # in Toronto when it names none. Nil when the line has no stamp; raises
  # ArgumentError for a zone that cannot be read, or anything but a whole stamp
  # (START_VALUE) after the colon.
  def self.parse_start(line)
    params, stamp = line.delete_prefix("DTSTART").split(":", 2)
    return if stamp.blank?
    raise ArgumentError, "unreadable start #{stamp}" unless stamp.match?(START_VALUE)
    return Time.parse(stamp) if stamp.end_with?("Z")

    zone_name = params.delete_prefix(";TZID=").presence || ZONE.name
    zone = ActiveSupport::TimeZone[zone_name] or raise ArgumentError, "unknown time zone #{zone_name}"
    zone.parse(stamp)
  end
  private_class_method :parse_start

  # Non-blank lines, each stripped (CRLF and leading whitespace tolerated). The
  # validator, rule_body and the controllers' parser all read lines this way.
  def self.lines(value)
    value.to_s.split("\n").filter_map { |line| line.strip.presence }
  end

  # The bare rule body ("FREQ=DAILY;COUNT=3") of a stored value, which may carry an
  # RRULE: prefix and DTSTART/EXDATE lines.
  def self.rule_body(rule_string)
    line = lines(rule_string).find { |l| l.start_with?("RRULE:") } || "RRULE:#{rule_string}"
    line.gsub("RRULE:", "").strip
  end

  # Each value of an EXDATE line (a line may list several, comma separated) with
  # the time it stands for. A stamp ending in Z is an instant; one without is
  # wall-clock time in the line's TZID, or in Toronto when it names none (as the
  # calendar views read it). A plain date (VALUE=DATE) is that day's midnight in
  # the zone. Any other value has no time.
  def self.exdate_values(line)
    params, values = line.split(":", 2)
    zone = ActiveSupport::TimeZone[params[/TZID=([^;:]+)/, 1].to_s] || ZONE
    values.to_s.split(",").map(&:strip).map { |value| [value, (zone.parse(value) if value.match?(EXDATE_VALUE))] }
  end

  # Epoch seconds of every EXDATE value in a stored rule that has a time.
  def self.exdate_instants(rule_string)
    lines(rule_string).grep(/\AEXDATE/).flat_map { |line| exdate_values(line).filter_map { |_, time| time&.to_i } }.to_set
  end

  # `series_start` stands in for a rule stored without a DTSTART.
  def initialize(text, series_start)
    @text = text
    @series_start = series_start
    @rrule, @dtstart, @other_lines = parts(text)
  end

  # What the calendar dialogs show of the series: its frequency, its weekdays (those with no ordinal, the ones it has
  # a box for) and the Toronto date it repeats until (nil when it does not end on a date).
  def dialog_fields
    body = self.class.rule_body(@text)
    until_stamp = body[/UNTIL=([\dTZ]+)/, 1]
    { frequency: body[/FREQ=(\w+)/, 1], weekdays: body[/BYDAY=([^;]+)/, 1].to_s.split(",") & WEEKDAYS,
      until: until_stamp && ZONE.parse(until_stamp).to_date.iso8601 }
  end

  # The series without the occurrence that starts at `start` ("delete this
  # event"), written again through the rrule gem.
  def without_occurrence(start)
    rewritten(@rrule, "EXDATE:#{start.utc.strftime(STAMP)}")
  end

  # The series ending at the last second of the Toronto day before the
  # occurrence that starts at `start` ("delete this and following events"): the
  # end the dialog's form writes for that date (wall_time.js endOfDateInstant).
  # The new UNTIL takes the place of any UNTIL or COUNT, wherever it stands and
  # however it is written (a rule may not hold both).
  # A rule repeats daily at its finest, so no earlier occurrence is lost, except
  # those of a yearly rule with BYMONTHDAY and a COUNT, which only a hand-made
  # request can store: the gem repeats it every month while it has the COUNT and
  # only in the month the series starts in without it.
  # A series with nothing left from that day on stays as it is written, so a
  # cut never lengthens one.
  def ending_before(start)
    day = start.in_time_zone(ZONE).beginning_of_day
    return @text if ended_before?(day)

    parts = @rrule.split(";").reject { |part| part.match?(/\A\s*(?:UNTIL|COUNT)\s*=/) }
    rewritten((parts + ["UNTIL=#{day.prev_day.end_of_day.utc.strftime(STAMP)}"]).join(";"))
  end

  # The rule as written with one EXDATE line appended, not rewritten through
  # the gem ("update this event": the occurrence becomes an event of its own).
  def appending_exdate(start)
    return @text if @text.blank? || start.blank?

    "#{@text}\nEXDATE:#{start.utc.strftime(STAMP)}"
  end

  # The series at the Toronto clock time of `at`, the series' new start ("update all events"). When the repeat in
  # `new_text` is unchanged (repeat_of) the series keeps its start date and its exclusions, which move with it to the
  # new time, and takes the rule as posted; otherwise `new_text` is the new rule.
  def with_time_from(new_text, at:)
    new_rrule, new_dtstart, = parts(new_text)
    return new_text unless @dtstart && new_dtstart && repeat_of(new_rrule) == repeat_of(@rrule)

    at_time_of(at, new_rrule)
  end

  # The series at the Toronto clock time of `at`, otherwise as it is stored: the same repeat, start date, end date and
  # exclusions ("update all events" with the repeat left alone). The end is written as the dialogs write it, the last
  # second of its date, so that a later time does not lose the last day.
  def moved_to(at)
    @rrule ? at_time_of(at, through_end_date(@rrule)) : @text
  end

  private

  # The series with the RRULE `rrule`, its start and its exclusions moved to the clock time of `at`.
  def at_time_of(at, rrule)
    start = @dtstart && start_line(at_clock_time(@dtstart, at))
    exclusions = @other_lines.flat_map { |line| moved_exclusions(line, at) }
    [start, "RRULE:#{rrule}", *exclusions].compact.join("\n")
  end

  def through_end_date(rrule)
    rrule.sub(/(?<=UNTIL=)[\dTZ]+/) do |stamp|
      case date = toronto_date(stamp)
      when Date then ZONE.local(date.year, date.month, date.day).end_of_day.utc.strftime(STAMP)
      else stamp
      end
    end
  end

  # The series as the calendars expand it, or the one `text` would make from the same start.
  def series(text = @text)
    starts_at = (@series_start || @dtstart).in_time_zone(ZONE) # a rule with its own start needs no series start
    RecurringSeries.new(rule: text, starts_at: starts_at, ends_at: starts_at)
  end

  # False for a rule that cannot be expanded: its end says nothing, and the cut replaces it.
  def ended_before?(time)
    series.ended_before?(time)
  rescue *RecurringSeries::UNREADABLE_RULE
    false
  end

  # What a rule repeats, to compare two: its parts in any order, with the end as
  # the date the dialogs show (dialog_fields). The form writes the end of that
  # day, whatever time the stored end has.
  def repeat_of(rrule)
    rrule.to_s.split(";").map { |part| part.sub(/(?<=\AUNTIL=)[\dTZ]+\z/) { |stamp| toronto_date(stamp) } }.sort
  end

  # The stamp itself when it is no date: a posted rule is validated only later.
  def toronto_date(stamp)
    return stamp unless stamp.match?(RecurringSeries::UNTIL_SHAPE)

    ZONE.parse(stamp).to_date
  rescue ArgumentError
    stamp
  end

  # An EXDATE line of a series that moves to the clock time of `at`: the values
  # moved_time moves are written as UTC stamps, the others stay as written.
  def moved_exclusions(line, at)
    return line unless line.start_with?("EXDATE")

    moves = self.class.exdate_values(line).to_h { |value, time| [value, time && moved_time(time, at)] }
    kept = moves.reject { |_, to| to }.keys
    stamps = moves.values.compact.map { |to| "EXDATE:#{to.utc.strftime(STAMP)}" }
    kept.empty? ? stamps : ["#{line.split(':').first}:#{kept.join(',')}", *stamps]
  end

  # Where an exclusion goes when the series moves to the clock time of `at`, or
  # nil when it stays. One at the series' time hides the occurrence of its date,
  # so it takes the new time. One already at the new time hides nothing now and
  # would hide an occurrence after the move, so it takes the old time.
  def moved_time(time, at)
    from = at_clock_time(time, @series_start)
    to = at_clock_time(time, at)
    return if from == to
    return to if time == from

    from if time == to
  end

  # When a series at the Toronto clock time of `clock` occurs on the Toronto date
  # of `date`, as it is expanded: a time the clocks skip moves forward, a time
  # they repeat is the first one.
  def at_clock_time(date, clock)
    day = date.in_time_zone(ZONE)
    time = clock.in_time_zone(ZONE)
    ZONE.local(day.year, day.month, day.day, time.hour, time.min, time.sec)
  end

  # The bare RRULE body, the DTSTART as a UTC time (nil when there is none) and
  # the other lines of a stored rule.
  def parts(text)
    lines = self.class.lines(text)
    rrule = lines.find { |l| l.start_with?("RRULE:") }&.delete_prefix("RRULE:")
    dtstart = lines.find { |l| l.start_with?("DTSTART") }
    [rrule, dtstart && self.class.start_of(dtstart)&.utc, lines.reject { |l| l.start_with?("RRULE:", "DTSTART") }]
  end

  # The start as it is written: Toronto wall-clock time, so the series keeps
  # its clock time across clock changes.
  def start_line(time)
    "DTSTART;TZID=#{ZONE.tzinfo.name}:#{wall_stamp(time)}"
  end

  def wall_stamp(time)
    time.in_time_zone(ZONE).strftime(WALL_STAMP)
  end

  # The rule written again through the rrule gem, with its start first. A rule that cannot be expanded is not cut:
  # this raises RecurringSeries::UNREADABLE_RULE.
  def rewritten(rrule, *extra_lines)
    series(rrule).check_readable
    rule = RRule::Rule.new(rrule, dtstart: @dtstart || @series_start)
    ([start_line(rule.dtstart), "RRULE:#{rule}"] + extra_lines + @other_lines).join("\n")
  end
end
