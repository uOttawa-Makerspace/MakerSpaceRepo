# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117200300_add_value_checks_to_volunteer_and_calendar_columns")

RSpec.describe AddValueChecksToVolunteerAndCalendarColumns do
  it_behaves_like "a migration adding value checks",
                  rows: {
                    volunteer_tasks: -> { create(:volunteer_task) },
                    volunteer_task_joins: -> { create(:volunteer_task_join) },
                    programs: -> { create(:program, :volunteer_program) },
                    events: -> { create(:event) },
                    staff_needed_calendars: lambda {
                      create(:staff_needed_calendar, space: create(:space), calendar_url: "https://calendar.example.test/x.ics")
                    },
                    staff_availability_exceptions: lambda {
                      create(:staff_availability_exception, staff_availability: create(:staff_availability),
                                                            start_at: Time.utc(2026, 1, 5, 14))
                    },
                    opening_hours: -> { create(:opening_hour, contact_info: create(:contact_info)) }
                  },
                  legacy: {
                    %i[volunteer_task_joins user_type] => ["Regular_user"],
                    %i[staff_needed_calendars role] => [nil, ""]
                  }
end
