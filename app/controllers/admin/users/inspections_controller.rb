# frozen_string_literal: true

# One read-only page that answers "why can't this member do X": their account state, memberships, certifications,
# programs and spaces, recent visits and card taps, and what they have open. It changes nothing; the admin user
# page links to it. Deleted accounts open too, as on the admin user page.
class Admin::Users::InspectionsController < AdminAreaController
  RECENT = 10

  layout "admin_area"

  def show
    @target = User.including_deleted.find(params[:user_id])
    load_memberships
    load_certifications
    load_programs_and_spaces
    load_activity
    load_orders
    load_requests
    load_lockers
  end

  private

  def load_memberships
    @covered_until = Membership.covered_until(@target)
    @memberships = @target.memberships.includes(:membership_tier).order(created_at: :desc, id: :desc).limit(RECENT)
  end

  def load_certifications
    @certifications = Certification.highest_certifications(@target.id).sort_by { |cert| cert.training.localized_name }
    @demoted_count = Certification.inactive.where(user_id: @target.id).count
  end

  def load_programs_and_spaces
    @programs = @target.programs.order(:program_type).pluck(:program_type)
    @team_memberships = @target.team_memberships.includes(:team).order(:id)
    @staff_space_names = @target.spaces.order(:name).pluck(:name)
    @managed_space_names = @target.supervised_spaces.order(:name).pluck(:name)
  end

  def load_activity
    @lab_sessions = @target.lab_sessions.includes(:space).newest_first.limit(RECENT)
    @last_visit_by_space = LabSession.where(user_id: @target.id).joins(:space).group("spaces.name")
                                     .order("spaces.name").maximum(:sign_in_time)
    @taps = TapBoxLog.where(user_id: @target.id).includes(:space).order(created_at: :desc, id: :desc).limit(RECENT)
  end

  def load_orders
    @open_cart = @target.open_cart
    @job_orders = JobOrder.unfinished.where(user_id: @target.id).preload(latest_job_order_status: :job_status)
                          .order(id: :desc).limit(RECENT)
  end

  def load_requests
    @bookings = SubSpaceBooking.pending.where(user_id: @target.id).where("end_time > ?", Time.current)
                               .includes(:sub_space).order(:start_time).limit(RECENT)
    @undelivered_help_count = Help.unfinished.where(user_id: @target.id).count
  end

  def load_lockers
    @locker_rentals = LockerRental.pending.or(LockerRental.assigned).where(rented_by: @target)
                                  .includes(:locker).order(:id)
  end
end
