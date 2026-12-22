# frozen_string_literal: true

module VolunteerHoursHelper
  # The outcome of a reviewed hour (approval true or false).
  def return_approval(approval)
    approval ? t("volunteer_area.hours.approval.approved") : t("volunteer_area.hours.approval.rejected")
  end
end
