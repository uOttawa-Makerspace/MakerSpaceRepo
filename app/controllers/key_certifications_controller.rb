class KeyCertificationsController < SessionsController
  include KeyAreaAccess

  before_action :signed_in
  before_action :ensure_can_request_keys
  before_action :set_key_certification, only: %i[update show destroy_pdf]
  before_action :ensure_owner, only: %i[update destroy_pdf]

  def show
    unless @key_certification.viewable_by?(@user)
      redirect_to user_path(@user.username),
                  alert: "You cannot access this page"
    end
  end

  def update
    saved = @key_certification.attach_pdf_uploads(params)
    @error = @key_certification.errors.full_messages.to_sentence unless saved

    respond_to do |format|
      format.html { redirect_back_or_to @user, alert: @error }
      format.json do
        if saved
          render json: { message: "Successfully updated key certifications" }
        else
          render json: { error: @error }, status: :unprocessable_content
        end
      end
    end
  end

  def destroy_pdf
    attachment = @key_certification.pdf_file_at(params[:file_number].to_i)

    if attachment&.attached?
      attachment.purge
      flash[:notice] = "Successfully deleted certification"
    else
      flash[:alert] = "Couldn't find attached file"
    end

    redirect_back(fallback_location: root_path)
  end

  private

  def set_key_certification
    @key_certification = KeyCertification.find(params[:id])
  end

  # Only the owner uploads or deletes files. Anyone else who reaches the page (staff, an admin, a Teams member) is
  # told so and nothing is changed.
  def ensure_owner
    return if @key_certification.owned_by?(@user)

    message = t("errors.key_certifications.not_owner")
    respond_to do |format|
      format.html { redirect_back_or_to @user, alert: message }
      format.json { render json: { error: message }, status: :forbidden }
    end
  end
end
