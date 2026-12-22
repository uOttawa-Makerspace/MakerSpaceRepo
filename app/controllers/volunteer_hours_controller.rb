# frozen_string_literal: true

# The staff overview of the hours stored for each volunteer. Hours are written when staff approve a task request.
class VolunteerHoursController < VolunteersController
  # Replaces the staff gate VolunteersController declares (a filter re-declared under the same name takes the
  # new only: list).
  before_action :ensure_staff, only: :volunteer_hour_per_user

  def volunteer_hour_per_user
    @total_volunteer_hour_approved = VolunteerHour.approved_hours_total
    # Pending hours are neither counted nor shown, so they do not put a member on the list.
    scope = User.where(id: User.volunteers.joins(:volunteer_hours).merge(VolunteerHour.processed)).by_name
    @pagy, @users_with_volunteer_hours = pagy(scope, limit: 15)
    @total_volunteers = User.volunteers.count
    user_ids = @users_with_volunteer_hours.map(&:id)
    @approved_totals = VolunteerHour.approved_totals_for(user_ids)
    @reviewed_hours = VolunteerHour.reviewed_for(user_ids)
  end
end
