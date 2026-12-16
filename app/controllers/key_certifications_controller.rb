class KeyCertificationsController < SessionsController
  include KeyAreaAccess

  before_action :signed_in
  before_action :ensure_can_request_keys
  before_action :set_key_certification, only: %i[update show destroy_pdf]

  def show
    if !@user.eql?(@key_certification.user) && !@user.admin?
      redirect_to user_path(@user.username),
                  alert: "You cannot access this page"
    end
  end

  def update
    saved = !@user.eql?(@key_certification.user) || @key_certification.attach_pdf_uploads(params)

    respond_to do |format|
      format.html do
        flash[:alert] = @key_certification.errors.full_messages.to_sentence unless saved
        redirect_back_or_to @user
      end
      format.json do
        if saved
          render json: { message: "Successfully updated key certifications" }
        else
          render json: { message: @key_certification.errors.full_messages.to_sentence },
                 status: :unprocessable_content
        end
      end
    end
  end

  def destroy_pdf
    if @user.eql?(@key_certification.user)
      attachment = @key_certification.pdf_file_at(params[:file_number].to_i)

      if attachment&.attached?
        attachment.purge
        flash[:notice] = "Successfully deleted certification"
      else
        flash[:alert] = "Couldn't find attached file"
      end
    end

    redirect_back(fallback_location: root_path)
  end

  private

  def set_key_certification
    @key_certification = KeyCertification.find(params[:id])
  end
end
