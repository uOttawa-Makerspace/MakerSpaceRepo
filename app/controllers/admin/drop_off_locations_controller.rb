class Admin::DropOffLocationsController < AdminAreaController
  before_action :set_location, only: %i[edit update destroy]

  def index
    @locations = DropOffLocation.all
  end

  def new
    @new_location = DropOffLocation.new
  end

  def edit
  end

  def create
    @new_location = DropOffLocation.new(drop_off_location_params)
    notice = t("admin_pages.drop_off_locations.flash.added")
    write_flash(@new_location, "errors.admin.drop_off_locations.not_created", notice) { @new_location.save }
    redirect_to admin_drop_off_locations_path
  end

  def update
    notice = t("admin_pages.drop_off_locations.flash.renamed")
    write_flash(@location, "errors.admin.drop_off_locations.not_updated", notice) do
      @location.update(params.expect(drop_off_location: [:name]))
    end
    redirect_to admin_drop_off_locations_path
  end

  def destroy
    notice = t("admin_pages.drop_off_locations.flash.deleted")
    write_flash(@location, "errors.admin.drop_off_locations.not_deleted", notice, destroy: true) { @location.destroy }
    redirect_to admin_drop_off_locations_path
  end

  private

  def drop_off_location_params
    params.permit(:name, drop_off_location: [:name])
  end

  def set_location
    @location = DropOffLocation.find(params[:id])
  end
end
