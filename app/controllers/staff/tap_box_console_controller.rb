class Staff::TapBoxConsoleController < StaffAreaController
  def show
    @logs = TapBoxLog.recent.includes(:display_user, :space)
  end
end
