class Admin::JobTypesController < AdminAreaController
  before_action :set_job_type, only: %i[edit update]

  def new
    @job_type = JobType.new
  end

  def create
    @job_type = JobType.new(job_type_params)
    write_flash(@job_type, "errors.admin.job_types.not_created", I18n.t("admin_pages.job_settings.flash.job_type_created")) { @job_type.save }
    redirect_to settings_job_orders_path
  end

  def edit
  end

  def update
    write_flash(@job_type, "errors.admin.job_types.not_updated", I18n.t("admin_pages.job_settings.flash.job_type_updated")) { @job_type.update(job_type_params) }
    redirect_to settings_job_orders_path
  end

  # def destroy
  #   if @job_type.destroy
  #     flash[:notice] = 'The Job Type has been deleted successfully'
  #   else
  #     flash[:alert] = 'An error occurred while deleting the Job Type.'
  #   end
  #   redirect_to settings_job_orders_path
  # end

  private

  def job_type_params
    params.require(:job_type).permit(
      :name,
      :name_fr,
      :description,
      :description_fr,
      :comments,
      :comments_fr,
      :service_fee,
      :multiple_files
    )
  end

  def set_job_type
    @job_type = JobType.find(params[:id])
  end
end
