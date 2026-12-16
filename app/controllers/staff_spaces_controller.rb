class StaffSpacesController < StaffAreaController
  include AdminOnly

  before_action :ensure_admin, only: :bulk_add_users

  def bulk_add_users
    unless params[:space_ids].present? && params[:user_ids].present?
      flash[:alert] = "Make sure you selected spaces and users."
      return redirect_back(fallback_location: root_path)
    end

    params[:user_ids].each do |user_name|
      user = User.find_by(username: user_name)
      next unless user
      # Make staff if not
      User.promote_to_staff!([user.id], actor: current_user)
      # Add spaces
      params[:space_ids].each do |space|
        StaffSpace.find_or_create_by(space_id: space, user_id: user.id)
      end
    end

    flash[:notice] = "Successfully added users to spaces."
    redirect_back(fallback_location: root_path)
  end
end
