class Admin::CalendarController < AdminAreaController
  include CalendarWindowed
  layout "admin_area"

  before_action :require_space_id, only: %i[unavailabilities_json imported_calendars_json]

  before_action :load_spaces, only: %i[index update_color]

  def index
    @space_id = shown_space_id
    @colors = StaffSpace.includes(:user).where(space_id: @space_id).map do |staff_space|
      { id: staff_space.user.id, name: staff_space.user.name, username: staff_space.user.username, color: staff_space.color }
    end.sort_by { |user| user[:name].downcase }
    @modal_staff = StaffSpace.conflicts(@space_id, [])
    flash.now[:alert] = "You are not assigned to any spaces." if @spaces.empty?
    load_sidebar
  end

  # Per staff member of the space: the occurrences of their unavailabilities in the window (CalendarWindow, required),
  # stored ones and those of their external calendars.
  def unavailabilities_json
    window = CalendarWindow.bounded(params)
    colors = StaffSpace.colors_in(params[:id])
    staff = StaffSpace.calendar_staff(params[:id]).includes(:staff_external_unavailabilities).order(name: :desc)
    stored = window.records(StaffUnavailability.where(user_id: staff.map(&:id))).group_by(&:user_id)
    render json: staff.map { |member|
      rows = stored.fetch(member.id, []).flat_map { |unavailability| stored_rows(unavailability, member.name, window) }
      { id: member.id, name: member.name, color: colors[member.id], unavailabilities: rows + external_rows(member, window) }
    }
  end

  # The space's imported calendars, with the occurrences of their entries in the window (CalendarWindow).
  def imported_calendars_json
    window = CalendarWindow.bounded(params)
    render json: StaffNeededCalendar.where(space_id: params[:id]).linked.flat_map { |calendar| calendar.feed_sources(window) }
  end

  def update_color
    staff_space = StaffSpace.find_by(user_id: params[:user_id], space_id: shown_space_id) if params[:user_id].present?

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

  def require_space_id
    render json: { error: "Space ID is required" }, status: :bad_request if params[:id].blank?
  end

  def load_spaces
    @spaces = Space.where(id: StaffSpace.where(user_id: current_user.id).select(:space_id))
  end

  # The one space the page shows (colours, event dialog, sidebar, forms): the admin's chosen space when it is one of
  # theirs, else their first space, else none.
  def shown_space_id
    (@spaces.find_by(id: @user.space_id) || @spaces.first)&.id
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

  def external_rows(staff, window)
    staff.staff_external_unavailabilities.flat_map do |external|
      external.fetch_calendar(name: StaffExternalUnavailability.display_name_for(staff.name)).feed_rows(window, prefix: "🚫 #{staff.name} - ", className: "unavailability")
    end
  end

  def render_color_error(key)
    render json: { status: "error", error: I18n.t(key) }, status: :unprocessable_entity
  end
end
