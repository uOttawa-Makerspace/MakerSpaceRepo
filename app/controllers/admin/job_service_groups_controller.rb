class Admin::JobServiceGroupsController < AdminAreaController
  before_action :set_job_service_group, only: %i[edit update destroy]

  def new
    @job_service_group = JobServiceGroup.new
  end

  def create
    @job_service_group = JobServiceGroup.new(job_service_group_params)
    write_flash(@job_service_group, "errors.admin.job_service_groups.not_created", I18n.t("admin_pages.job_settings.flash.group_created")) { @job_service_group.save }
    redirect_to settings_job_orders_path
  end

  def edit
  end

  def update
    write_flash(@job_service_group, "errors.admin.job_service_groups.not_updated", I18n.t("admin_pages.job_settings.flash.group_updated")) { @job_service_group.update(job_service_group_params) }
    redirect_to settings_job_orders_path
  end

  def destroy
    write_flash(@job_service_group, "errors.admin.job_service_groups.not_deleted", I18n.t("admin_pages.job_settings.flash.group_deleted"), destroy: true) { @job_service_group.destroy }
    redirect_to settings_job_orders_path
  end

  private

  def job_service_group_params
    params.require(:job_service_group).permit(
      :name,
      :name_fr,
      :description,
      :description_fr,
      :text_field,
      :multiple,
      :job_type_id
    )
  end

  def set_job_service_group
    @job_service_group = JobServiceGroup.find(params[:id])
  end
end
