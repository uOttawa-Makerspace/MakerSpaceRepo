class Admin::CertificationsController < AdminAreaController
  before_action :set_certification, only: %i[update destroy]
  before_action :require_certification_user, only: :update
  before_action :refuse_duplicate_restore, only: :update

  def show
    @certification = Certification.includes(training_session: :training).find(params[:id])
    @earner = @certification.user || raise(ActiveRecord::RecordNotFound)
  end

  def update
    past_demotion_reason = @cert.demotion_reason
    if @cert.update(certification_params)
      user = @cert.user
      if @cert.active
        user.flag_message =
          user.flag_message.gsub(
            "; This user was demoted in '#{@cert.training.name_en}' because '#{past_demotion_reason}'",
            ""
          )
        user.flagged = false if user.flag_message.blank?
      else
        @cert.update(demotion_staff: @user)
        if user.flag_message.blank?
          user.flag_message =
            "; This user was demoted in '#{@cert.training.localized_name}' because '#{@cert.demotion_reason}'"
        else
          user.flag_message +=
            "; This user was demoted in '#{@cert.training.localized_name}' because '#{@cert.demotion_reason}'"
        end
        user.flagged = true
      end
      user.save
      flash[:notice] = t("admin_area.certifications.flash.updated")
    else
      flash[:alert] = validation_message(@cert, "errors.admin.certifications.not_updated")
    end
    redirect_to @cert.active ? demotions_admin_certifications_path : user_path(@cert.user.username)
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
    search_params = params[:search]
    @demotions = Certification.filter_by_attribute(search_params)
    respond_to do |format|
      format.html
      format.js
    end
  end

  private

  def certification_params
    params.require(:certification).permit(:active, :demotion_reason)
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
