class Admin::JobServicesController < AdminAreaController
  before_action :set_job_service, only: %i[edit update destroy]

  def new
    @job_service = JobService.new
  end

  def create
    @job_service = JobService.new(job_service_params)
    save_form(:new, "errors.admin.job_services.not_created", I18n.t("admin_pages.job_settings.flash.service_created"),
              to: settings_job_orders_path) { @job_service.save }
  end

  def edit
  end

  def update
    save_form(:edit, "errors.admin.job_services.not_updated", I18n.t("admin_pages.job_settings.flash.service_updated"),
              to: settings_job_orders_path) do
      @job_service.update_or_draft(job_service_params) { |draft| @job_service = draft }
    end
  end

  def destroy
    write_flash(@job_service, "errors.admin.job_services.not_deleted", I18n.t("admin_pages.job_settings.flash.service_deleted"), destroy: true) { @job_service.destroy }
    redirect_to settings_job_orders_path
  end

  private

  def job_service_params
    params.require(:job_service).permit(
      :name,
      :name_fr,
      :description,
      :description_fr,
      :unit,
      :required,
      :internal_price,
      :external_price,
      :job_service_group_id,
      :job_order_id
    )
  end

  def set_job_service
    @job_service = JobService.find(params[:id])
  end
end
