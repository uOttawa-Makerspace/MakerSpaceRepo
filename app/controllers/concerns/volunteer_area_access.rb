# frozen_string_literal: true

# The volunteer area's gate: staff, admins and volunteer-program members. Guests are sent to login; other
# users are refused. Staff-only pages of the area use StaffOnly#ensure_staff.
module VolunteerAreaAccess
  extend ActiveSupport::Concern

  included do
    require_authorization
  end

  private

  def volunteer_access
    return signed_in unless signed_in?

    if current_user.staff? || current_user.volunteer?
      record_authorization!(:volunteer)
    else
      deny_volunteer_area
    end
  end

  def deny_volunteer_area
    flash[:alert] = I18n.t("volunteer_area.flash.no_access")
    redirect_to root_path
  end
end
