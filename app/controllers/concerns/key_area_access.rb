# frozen_string_literal: true

# The key area's gate: key requests and key certifications are for users who may request keys (staff, admins
# and Teams program members, User#can_request_keys?). A signed-in user who may not is refused through
# `authorization_denied` (a page goes home with the no-access message, anything else gets 403). Controllers
# run `signed_in` before it.
module KeyAreaAccess
  private

  def ensure_can_request_keys
    return authorization_denied unless current_user.can_request_keys?

    record_authorization!(:can_request_keys)
  end
end
