class Admin::JobOptionsController < AdminAreaController
  before_action :set_job_option, only: %i[edit update destroy]

  def new
    @job_option = JobOption.new
  end

  def create
    @job_option = JobOption.new(job_option_params)
    save_form(:new, "errors.admin.job_options.not_created", I18n.t("admin_pages.job_settings.flash.option_created"),
              to: settings_job_orders_path) { @job_option.save }
  end

  def edit
  end

  def update
    save_form(:edit, "errors.admin.job_options.not_updated", I18n.t("admin_pages.job_settings.flash.option_updated"),
              to: settings_job_orders_path) do
      @job_option.update_or_draft(job_option_params) { |draft| @job_option = draft }
    end
  end

  def destroy
    write_flash(@job_option, "errors.admin.job_options.not_deleted", I18n.t("admin_pages.job_settings.flash.option_deleted"), destroy: true) { @job_option.destroy }
    redirect_to settings_job_orders_path
  end

  private

  def job_option_params
    params.require(:job_option).permit(
      :name,
      :name_fr,
      :description,
      :description_fr,
      :need_files,
      :fee,
      :is_job_wide,
      job_type_ids: []
    )
  end

  def set_job_option
    @job_option = JobOption.find(params[:id])
  end
end
