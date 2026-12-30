class Admin::CalendarController < AdminAreaController
  include CalendarWindowed
  layout "admin_area"

  before_action :require_space_id, only: %i[unavailabilities_json imported_calendars_json events_elsewhere_json]

  def index
    @spaces = current_user.calendar_spaces
    @space_id = current_user.calendar_space&.id
    @colors = StaffSpace.calendar_colors(@space_id)
    @modal_staff = StaffSpace.conflicts(@space_id, [])
    flash.now[:alert] = "You are not assigned to any spaces." if @spaces.empty?
    load_sidebar
    @look = NewLook.new(:calendar)
    @new_look = @look.on_for?(current_user)
    @staff_rows = StaffSpace.staff_view_rows(@sidebar_staff.to_a) if @new_look
  end

  # Per staff member of the space: the occurrences of their unavailabilities in the window (CalendarWindow, required),
  # stored ones and those of their external calendars, and how many of those calendars could not be read.
  def unavailabilities_json
    window = CalendarWindow.bounded(params)
    colors = StaffSpace.colors_in(params[:id])
    staff = StaffSpace.calendar_staff(params[:id]).includes(:staff_external_unavailabilities).order(name: :desc)
    stored = window.records(StaffUnavailability.where(user_id: staff.map(&:id))).group_by(&:user_id)
    render json: staff.map { |member| member_entry(member, colors[member.id], stored.fetch(member.id, []), window) }
  end

  # The space's imported calendars, with the occurrences of their entries in the window (CalendarWindow).
  def imported_calendars_json
    window = CalendarWindow.bounded(params)
    render json: StaffNeededCalendar.where(space_id: params[:id]).linked.map { |calendar| calendar.admin_feed_source(window) }
  end

  # The events of other spaces in the window (CalendarWindow) that keep the space's staff, for the staff view.
  def events_elsewhere_json
    render json: Event.rows_elsewhere(params[:id], CalendarWindow.bounded(params))
  end

  def update_color
    staff_space = calendar_staff_space(params[:user_id])

    if params[:color].blank?
      render_color_error("errors.calendar.color_blank")
    elsif staff_space.nil?
      render_color_error("errors.calendar.staff_not_in_space")
    elsif staff_space.update(color: params[:color])
      render json: { status: "ok" }
    else
      render_color_error("errors.calendar.color_invalid")
    end
  end

  private

  # The row of this user in the space the page shows, nil when they are not on it.
  def calendar_staff_space(user_id)
    StaffSpace.find_by(user_id: user_id, space_id: current_user.calendar_space&.id) if user_id.present?
  end

  def require_space_id
    render json: { error: "Space ID is required" }, status: :bad_request if params[:id].blank?
  end

  # The sidebar lists the shown space's event types, its staff and its imported calendars.
  def load_sidebar
    return if @space_id.nil?

    @hidden = %i[hidden_staff hidden_staff_events hidden_events hidden_calendars].index_with { |param| params[param].to_s.split(",") }
    @event_types = Event.types_in(@space_id)
    @sidebar_staff = StaffSpace.calendar_sidebar(@space_id)
    @imported_calendars = StaffNeededCalendar.where(space_id: @space_id).linked
  end

  def stored_rows(unavailability, staff_name, window)
    unavailability.feed_rows(window, title: "🚫 #{staff_name} - #{unavailability.title}", className: "unavailability",
                                     extendedProps: { name: staff_name, title: unavailability.title, description: unavailability.description })
  end

  def member_entry(member, color, stored, window)
    name = StaffExternalUnavailability.display_name_for(member.name)
    calendars = member.staff_external_unavailabilities.map { |external| external.fetch_calendar(name: name) }
    rows = stored.flat_map { |unavailability| stored_rows(unavailability, member.name, window) } +
           calendars.flat_map { |calendar| calendar.feed_rows(window, prefix: "🚫 #{member.name} - ", className: "unavailability") }
    { id: member.id, name: member.name, color: color, unavailabilities: rows, unreadableCalendars: calendars.count(&:failed?) }
  end

  def render_color_error(key)
    render json: { status: "error", error: I18n.t(key) }, status: :unprocessable_entity
  end
end
