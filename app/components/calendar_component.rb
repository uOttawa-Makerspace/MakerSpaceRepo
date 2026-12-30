# frozen_string_literal: true

# The frame of a full calendar: the spinner shown until the calendar is drawn, a status line, and the calendar
# element with its words (calendar_texts_data) under the sign that a feed is loading. The page's wrapper names the
# Stimulus controller that fills it, one built on app/javascript/src/calendar_frame_controller.js.
#
# controller: that controller's identifier; the frame writes its targets (container, failures, loading, calendar,
#             spinner).
# id:         the id of the calendar element, which the id of its container starts with.
# drawable:   false for a page that has no calendar to draw, which gets no spinner.
#
# Every id the frame writes comes from `id`, so two frames on a page take two ids.
#
# The `above` slot goes over the calendar (a button). The `sidebar` slot is a column beside it. A page given
# `phone_views` (CalendarPhoneHeadComponent::VIEWS, or its own) has the head of a phone with those views and shows a
# day or a list on a narrow window; the `phone_action` slot is the head's main button, which carries
# data-calendar-phone-action.
#
# A page may also pass the attributes and layout classes of ApplicationComponent.
class CalendarComponent < ApplicationComponent
  renders_one :above
  renders_one :sidebar
  renders_one :phone_action

  def initialize(controller:, id:, drawable: true, phone_views: nil, **attributes)
    super(**attributes)
    @controller = controller
    @id = id
    @drawable = drawable
    @phone_views = phone_views
  end

  private

  # A page's one "calendar" keeps the id the specs and the accessibility audit wait for.
  def spinner_id = @id == "calendar" ? "spinner_container" : "#{@id}_spinner"

  def target(name) = { "#{@controller}-target" => name }
end
