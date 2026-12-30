# frozen_string_literal: true

# The head of a full calendar on a phone: the month with arrows that go a week, a way back to today and the page's main
# button (the content), the views as a row of equal buttons, and the week's seven days. The frame's controller shows it
# below 768px only, and tells it what is shown; the calendar-phone-head controller (app/javascript/controllers) draws it
# and dispatches what is picked.
#
# controller: the frame's controller, which takes what is picked (its `choose` action) and of which this is the
#             `phoneHead` target.
# views:      the calendar's view each button of the row shows, with the name of its words. A page with a view of its
#             own gives them all.
class CalendarPhoneHeadComponent < ApplicationComponent
  # The calendar's view each button shows, with the name of its words.
  VIEWS = { "timeGridDay" => :day, "listWeek" => :list }.freeze

  def initialize(controller:, views: VIEWS, **attributes)
    super(**attributes)
    @controller = controller
    @views = views
  end

  private

  def frame_data
    { controller: "calendar-phone-head", "#{@controller}-target": "phoneHead",
      action: "calendar-phone-head:choose->#{@controller}#choose",
      "calendar-phone-head-today-word-value": word(:today) }
  end

  def word(name) = t(name, scope: "calendar_phone_head")
end
