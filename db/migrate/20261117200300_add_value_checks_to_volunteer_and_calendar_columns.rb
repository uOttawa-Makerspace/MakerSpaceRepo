# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Holds the volunteer, program, calendar and opening hours columns to the values the app writes,
# with a database check on each (ValueCheckGuard: counts first and stops, changing nothing, if a row holds another
# value). No row is changed. `down` only drops the checks.
class AddValueChecksToVolunteerAndCalendarColumns < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  # The integers of the OpeningHour enums (open, closed, hidden).
  OPENING = [0, 1, 2].freeze

  CHECKS = {
    volunteer_tasks: { status: %w[open completed] },
    # 'Regular_user' stays allowed on purpose: a regular user added to a task as staff is stored with the
    # capitalised role.
    volunteer_task_joins: { user_type: %w[Volunteer Staff Admin Regular_user] },
    programs: { program_type: ["Volunteer Program", "Development Program", "Teams Program"] },
    events: { event_type: %w[shift training meeting other unavailability] },
    staff_needed_calendars: { role: ["", "open_hours"] },
    # The integers of the StaffAvailabilityException covers enum (one_time, all_after).
    staff_availability_exceptions: { covers: [0, 1] },
    opening_hours: %w[closed_all_week sunday_closed_all_day monday_closed_all_day tuesday_closed_all_day
                      wednesday_closed_all_day thursday_closed_all_day friday_closed_all_day
                      saturday_closed_all_day].to_h { |column| [column.to_sym, OPENING] }
  }.freeze

  def up = add_value_checks(CHECKS)

  def down = remove_value_checks(CHECKS)
end
