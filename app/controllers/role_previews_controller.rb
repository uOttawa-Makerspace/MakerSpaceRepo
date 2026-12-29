# frozen_string_literal: true

# POST /role_preview: an admin starts previewing the site as staff or as a regular user (RolePreview).
# DELETE /role_preview: ends the preview. Exiting is allowed while previewing (the site is otherwise
# read-only then) and for any signed-in user, whatever role is previewed: it only drops the session key.
# Only a cookie session previews: an admin signed in with a Bearer token (the staff app) is refused.
# Both close the user's websocket connections, so open channels reconnect under the role now in effect.
class RolePreviewsController < ApplicationController
  require_authorization
  skip_before_action :refuse_changes_while_previewing, only: :destroy
  before_action :ensure_may_preview, only: :create
  before_action :ensure_signed_in, only: :destroy

  def create
    previewed_role = params[:role].to_s
    return refuse_unknown_role unless current_user.previewable_role?(previewed_role)

    RolePreview.start(session, current_user, previewed_role)
    current_user.disconnect_cable!
    redirect_to root_path, notice: t("role_previews.started", as_role: RolePreview.as_role(previewed_role))
  end

  def destroy
    if RolePreview.active?(session)
      RolePreview.stop(session, current_user)
      current_user.disconnect_cable!
    end
    redirect_to root_path, notice: t("role_previews.stopped")
  end

  private

  def refuse_unknown_role
    redirect_to root_path, alert: t("role_previews.unknown_role")
  end

  def ensure_may_preview
    return signed_in unless signed_in?
    return authorization_denied unless session_user&.can_preview_roles?

    record_authorization!(:can_preview_roles?)
  end

  def ensure_signed_in
    return signed_in unless signed_in?

    record_authorization!(:signed_in)
  end
end
