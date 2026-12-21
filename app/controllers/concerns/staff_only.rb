# frozen_string_literal: true

# The staff-only gate (User#staff? admits staff and admins). A guest is sent to sign in, and back
# afterwards, whatever the format (the staff area also serves spreadsheet downloads); a signed-in user
# who is not staff is refused through `authorization_denied` (a page goes home with the no-access
# message, anything else gets 403). Controllers add `before_action :ensure_staff` with whatever
# `only:`/`except:` they need.
module StaffOnly
  private

  def ensure_staff
    return redirect_to(login_path(back_to: login_back_to)) unless signed_in?
    return authorization_denied unless current_user.staff?

    record_authorization!(:staff)
  end
end
