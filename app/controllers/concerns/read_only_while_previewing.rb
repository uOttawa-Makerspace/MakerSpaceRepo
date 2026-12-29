# frozen_string_literal: true

# While an admin previews another role (RolePreview) the site is read-only: anything but GET/HEAD is refused
# with a message, and nothing runs. ApplicationController runs the check before every action; exiting the
# preview, signing out and switching the language skip it. Active Storage direct uploads are not
# ApplicationController actions: DirectUploadAuthentication refuses them the same way.
module ReadOnlyWhilePreviewing
  extend ActiveSupport::Concern

  private

  # A request without a preview never loads the user here.
  def refuse_changes_while_previewing
    return if request.get? || request.head?
    return unless RolePreview.active?(session) && session_user&.previewing_role?

    refuse_change(RolePreview.read_only_message(session_user.previewed_role))
  end

  # A page (also a Turbo form) goes back where it came from with the message; 303 so fetch() does not
  # replay a PATCH/DELETE. A script, XHR or JSON request gets 403 with the message.
  def refuse_change(message)
    respond_to do |format|
      format.html do
        next render(plain: message, status: :forbidden) if request.xhr?

        redirect_to same_host_referer&.request_uri || root_path, alert: message, status: :see_other
      end
      format.json { render json: { error: message }, status: :forbidden }
      format.any { render plain: message, status: :forbidden, content_type: "text/plain" }
    end
  end
end
