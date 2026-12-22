class Admin::CertificationsController < AdminAreaController
  before_action :set_certification, only: %i[update destroy]
  before_action :require_certification_user, only: :update
  before_action :refuse_duplicate_restore, only: :update

  def show
    @certification = Certification.find(params[:id])
    @earner = @certification.user || raise(ActiveRecord::RecordNotFound)
  end

  def update
    @cert.update_standing!(certification_params, by: @user)
    flash[:notice] = t("admin_area.certifications.flash.updated")
    redirect_after_update
  rescue ActiveRecord::RecordInvalid => e
    flash[:alert] = validation_message(e.record, "errors.admin.certifications.not_updated")
    redirect_after_update
  end

  def destroy
    write_flash(@cert, "errors.admin.certifications.not_deleted", t("admin_area.certifications.flash.deleted"), destroy: true) { @cert.destroy }
    redirect_to demotions_admin_certifications_path
  end

  def open_modal
    @certification_modal = Certification.find(params[:id])
    raise ActiveRecord::RecordNotFound if @certification_modal.user.nil?

    respond_to { |format| format.js }
  end

  def demotions
    demoted = Certification.filter_by_attribute(params[:search]).includes(:user, :demotion_staff)
    @demotions = Certification.preload_trainings_and_trainers(demoted.order(updated_at: :desc, id: :desc).to_a)
    respond_to do |format|
      format.html
      format.js
    end
  end

  private

  def certification_params
    params.require(:certification).permit(:active, :demotion_reason)
  end

  def redirect_after_update
    redirect_to @cert.active ? demotions_admin_certifications_path : user_path(@cert.user.username)
  end

  def set_certification
    @cert = Certification.unscoped.find(params[:id])
  end

  # Restoring a deactivated certification is refused while the user holds an active one for the
  # same training and level; nothing is changed.
  def refuse_duplicate_restore
    return unless ActiveModel::Type::Boolean.new.cast(certification_params[:active]) && @cert.duplicate_held?

    flash[:alert] = I18n.t("errors.admin.certifications.restore_duplicate")
    redirect_to demotions_admin_certifications_path
  end

  # A certification row with no user cannot be demoted or reinstated (there is no one to flag
  # or send the admin to), like #show.
  def require_certification_user
    raise ActiveRecord::RecordNotFound if @cert.user.nil?
  end
end
