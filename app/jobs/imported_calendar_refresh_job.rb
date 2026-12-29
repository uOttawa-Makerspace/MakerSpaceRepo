# frozen_string_literal: true

# Downloads the linked outside calendars (ImportedCalendar.refresh), so a page reads a kept copy instead of waiting for
# other servers. Each distinct link once: every space's and every current staff member's, on a schedule
# (config/recurring.yml); or only one space's or one staff member's, queued after they are saved. The arguments are
# record ids, never a link. One run at a time; a link that fails does not stop the others.
class ImportedCalendarRefreshJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: "all", duration: 15.minutes

  def perform(space_id: nil, user_id: nil)
    links(space_id, user_id).each { |url| ImportedCalendar.refresh(url) }
  end

  private

  def links(space_id, user_id)
    return StaffNeededCalendar.where(space_id: space_id).links if space_id
    return StaffExternalUnavailability.where(user_id: user_id).links if user_id

    StaffNeededCalendar.links | StaffExternalUnavailability.of_current_staff.links
  end
end
