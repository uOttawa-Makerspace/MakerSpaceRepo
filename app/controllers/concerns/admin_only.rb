# frozen_string_literal: true

# The admin-only gate. A guest is sent to sign in (and back afterwards; a script or JSON request gets
# 401 instead); a signed-in user who is not an admin is refused through `authorization_denied` (a page
# goes home with the no-access message, anything else gets 403). Controllers add
# `before_action :ensure_admin` with whatever `only:`/`except:` they need.
module AdminOnly
  private

  def ensure_admin
    return signed_in unless signed_in?
    return authorization_denied unless current_user.admin?

    record_authorization!(:admin)
  end
end
