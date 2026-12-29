# frozen_string_literal: true

# Live streams (turbo_stream_from) are for staff and admins: anyone else is refused when they subscribe or reconnect.
# The role is the one loaded when the connection opened; taking it away closes the connection (User#change_role!).
module StaffOnlyStreams
  extend ActiveSupport::Concern

  included { before_subscribe :require_staff }

  private

  def require_staff
    return if current_user&.staff?

    reject
    throw :abort # no stream is started for them
  end
end
