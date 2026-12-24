# frozen_string_literal: true

# The frame of a full calendar: the spinner shown until the calendar is drawn, a status line, and the calendar
# element with its words (calendar_texts_data). The page's wrapper names the Stimulus controller that fills it,
# one built on app/javascript/src/calendar_frame_controller.js.
#
# controller: that controller's identifier; the frame writes its targets (container, failures, calendar, spinner).
# id:         the id of the calendar element, which the id of its container starts with.
# drawable:   false for a page that has no calendar to draw, which gets no spinner.
#
# Every id the frame writes comes from `id`, so two frames on a page take two ids.
#
# The `above` slot goes over the calendar (a button). The `sidebar` slot is a column beside it.
#
# A page may also pass the attributes and layout classes of ApplicationComponent.
class CalendarComponent < ApplicationComponent
  renders_one :above
  renders_one :sidebar

  def initialize(controller:, id:, drawable: true, **attributes)
    super(**attributes)
    @controller = controller
    @id = id
    @drawable = drawable
  end

  private

  # A page's one "calendar" keeps the id the specs and the accessibility audit wait for.
  def spinner_id = @id == "calendar" ? "spinner_container" : "#{@id}_spinner"

  def target(name) = { "#{@controller}-target" => name }

  def calendar_element
    data = target("calendar").merge(helpers.calendar_texts_data)
    tag.div(id: @id, class: sidebar? ? "col-md-9 w-md-100" : nil, data: data)
  end
end
