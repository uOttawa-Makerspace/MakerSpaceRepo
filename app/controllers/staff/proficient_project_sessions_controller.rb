class Staff::ProficientProjectSessionsController < StaffDashboardController
  layout "staff_area"

  def show
    @current_proficient_project_session = ProficientProjectSession.find(params[:id])
  end
end
