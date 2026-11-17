class Staff::MyCalendarController < StaffAreaController
  layout "staff_area"

  # The colour of an event nobody is assigned to, and of an assignee with no colour in the space.
  UNASSIGNED_BLUE = '#3788d8'

  def index
    @spaces = Space.all.where(
      id: StaffSpace.where(user_id: current_user.id).pluck(:space_id)
    )
    # Only a space the page offers can be selected; a stored space the user is no longer assigned to is skipped.
    @space_id = (@spaces.find_by(id: current_user.space_id) || @spaces.first)&.id
  end

  def json
    return render_calendar_error(:space_required, :bad_request) if params[:id].blank?
    return render_calendar_error(:space_not_assigned, :forbidden) unless space_readable?

    start_date, end_date = date_range
    return render_calendar_error(:invalid_date, :bad_request) if start_date.nil?
    return render_calendar_error(:range_too_long, :unprocessable_content) if Event.feed_range_too_long?(start_date, end_date)

    # Single events outside the date range are left out before anything is read from them.
    events = requested_events.select { |event| listed?(event, start_date, end_date) }
    preload_assignments(events)
    render json: events.flat_map { |event| feed_rows(event, start_date, end_date) }
  end

  private

  # Staff read the schedule of the spaces they are assigned to (the spaces the page offers); admins read any.
  def space_readable?
    current_user.admin? || StaffSpace.exists?(user_id: current_user.id, space_id: params[:id])
  end

  # The space's published events, optionally of one type and with one assignee.
  def requested_events
    events = Event.where(space_id: params[:id], draft: false)
    events = events.where(event_type: params[:event_type]) if params[:event_type].present?
    return events if params[:user_id].blank?

    events.joins(:event_assignments).where(event_assignments: { user_id: params[:user_id] }).distinct
  end

  def within?(event, start_date, end_date) = event.start_time >= start_date && event.end_time <= end_date

  # A series is expanded later; a single event is listed when it lies wholly in the range.
  def listed?(event, start_date, end_date) = event.recurrence_rule.present? || within?(event, start_date, end_date)

  # A series' occurrences in the range, or a single event's own row.
  def feed_rows(event, start_date, end_date)
    event.recurrence_rule.present? ? expand_recurring_event(event, start_date, end_date) : [format_event(event)]
  end

  # The parsed time, nil when the param is absent; ArgumentError when it is not a date.
  def parse_range_param(value)
    return if value.blank?

    Time.zone.parse(value) || raise(ArgumentError)
  end

  # [start, end], both nil when a bound is not a date; a missing end is 50 days after the start (or now), a missing start the longest span before the end.
  def date_range
    start_date = parse_range_param(params[:start])
    end_date = parse_range_param(params[:end]) || (start_date || Time.zone.now) + 50.days
    [start_date || end_date - Event::MAX_FEED_RANGE, end_date]
  rescue ArgumentError
    [nil, nil]
  end

  def render_calendar_error(cause, status)
    render json: { error: I18n.t("errors.staff.my_calendar.#{cause}"), reference: error_reference }, status: status
  end

  def expand_recurring_event(event, start_date, end_date)
    # Bounded: rules stored before validation existed (e.g. MINUTELY)
    # must not pin a worker. Same caps as the /api/v1 shifts serializer.
    found = RecurringSeries.for_record(event).occurrences_starting_in(
      start_date..end_date, limit: Api::V1::ShiftEventSerializer::MAX_OCCURRENCES_PER_EVENT
    )
    found.occurrences.map do |occurrence|
      # The occurrence's own start in the id keeps ids unique within the series.
      format_event(event, occurrence.starts_at, occurrence.ends_at).merge(id: "event-#{event.id}-#{occurrence.starts_at.to_i}")
    end
  rescue => e
    # Report it (event id only), then fall back: return the
    # original event if within date range
    report_unexpected(e, event_id: event.id)
    within?(event, start_date, end_date) ? [format_event(event)] : []
  end

  # The assignments (and the staff behind them) of the events that are about to be formatted.
  def preload_assignments(events)
    ActiveRecord::Associations::Preloader.new(records: events, associations: { event_assignments: :user }).call
  end

  # Each staff member's colour in the requested space, read once per request.
  def space_colors
    @space_colors ||= StaffSpace.where(space_id: params[:id]).order(id: :desc).pluck(:user_id, :color).to_h
  end

  def format_event(event, start_time = event.start_time, end_time = event.end_time)
    {
      id: "event-#{event.id}",
      title: feed_title(event),
      start: start_time.iso8601,
      end: end_time.iso8601,
      allDay: CalendarTime.all_day?(start_time, end_time),
      extendedProps: {
        name: event.event_type.capitalize,
        draft: event.draft,
        description: event.description,
        eventType: event.event_type,
        hasCurrentUser: event.event_assignments.any? { |assignment| assignment.user.id == current_user.id },
        background: event.event_assignments.empty? ? UNASSIGNED_BLUE : event.feed_background(space_colors, fallback: UNASSIGNED_BLUE)
      }
    }
  end

  # The stored title, or for a type-titled event with assignees "<type> for <assignees>"; a training names its
  # training, course and language instead of the type. The feed holds no drafts, so no title is marked as one.
  def feed_title(event)
    return event.title.to_s unless event.titled_by_assignees?

    subject = event.event_type == 'training' ? "#{event.training.name} (#{event.course_name.name} - #{event.language})" : event.event_type.capitalize
    "#{subject} for #{event.event_assignments.map { |assignment| assignment.user.name }.join(', ')}"
  end
end
