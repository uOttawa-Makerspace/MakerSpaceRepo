# frozen_string_literal: true

# One read-only page that answers "why can't this member do X": their account state, memberships, certifications,
# programs and spaces, recent visits and card taps, and what they have open. It changes nothing; the admin user
# page links to it. Deleted accounts open too, as on the admin user page.
class Admin::Users::InspectionsController < AdminAreaController
  layout "admin_area"

  def show
    @target = User.including_deleted.find(params[:user_id])
  end
end
