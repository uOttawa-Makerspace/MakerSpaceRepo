class StaffSpacesController < StaffAreaController
  include AdminOnly

  before_action :ensure_admin, only: :bulk_add_users

  def bulk_add_users
    unless params[:space_ids].present? && params[:user_ids].present?
      flash[:alert] = "Make sure you selected spaces and users."
      return redirect_back(fallback_location: root_path)
    end

    User.promote_and_add_spaces!(params[:user_ids], params[:space_ids], actor: current_user)
    flash[:notice] = "Successfully added users to spaces."
    redirect_back(fallback_location: root_path)
  rescue User::SpacesNotAssignedError => e
    flash[:alert] = t("admin_area.users.flash.spaces_not_changed", name: e.user.name)
    redirect_back(fallback_location: root_path)
  end
end
