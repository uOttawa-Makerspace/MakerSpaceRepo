class QuickAccessLinksController < SessionsController
  before_action :check_user

  # Only admins, and only on their own links.
  def check_user
    # the header's pin of an ended session is told to sign in
    return signed_in if request.format.json? && !signed_in?
    return if current_user.admin? && own_link_or_none?

    refusal = "You can't do that"
    respond_to do |format|
      format.html { redirect_to root_path, notice: refusal }
      format.json { render json: { error: refusal }, status: :forbidden }
    end
  end

  def own_link_or_none?
    params[:id].blank? || QuickAccessLink.find(params[:id]).user_id == current_user.id
  end

  def create
    qal =
      QuickAccessLink.new(
        user_id: current_user.id,
        name: params[:name],
        path: params[:path]
      )
    if qal.save
      # no response to trigger default reload
      # redirect_back fallback_location: root_path
    else
      refuse_pin(validation_message(qal, "failed_saves.quick_access_link"))
    end
  end

  def update
    if params[:name].blank? || params[:path].blank?
      QuickAccessLink.find(params[:id]).destroy
      redirect_to user_path(current_user.username)
      return
    end
    quick_link = QuickAccessLink.find(params[:id])
    if quick_link.update(name: params[:name], path: params[:path])
      #redirect_back fallback_location: user_path(current_user.username), notice: "Link updated"
    else
      redirect_back fallback_location: user_path(current_user.username),
                    alert: validation_message(quick_link, "failed_saves.quick_access_link_update")
    end
  end

  def delete
    QuickAccessLink.find(params[:id]).destroy
    # For delete we want to redirect, because for some reason turbo does not reload on delete methods
    # Might be something application side that disables that for some reason, but I haven't been able to find it.
    # The bar of a refused form names the page to come back to, because that form's own address answers no visit.
    form_page = safe_back_to
    form_page ? redirect_to(form_page) : redirect_back(fallback_location: root_path)
  end

  private

  # The pin of the header asks for JSON and says the reason where it was pressed; a form is sent back with it.
  def refuse_pin(reason)
    respond_to do |format|
      format.html { redirect_back fallback_location: root_path, alert: reason }
      format.json { render json: { error: reason }, status: :unprocessable_content }
    end
  end
end
