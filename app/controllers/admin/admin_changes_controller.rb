# frozen_string_literal: true

# The change history of member accounts (AdminChange), newest first: every member's, or one member's
# (subject_id), filtered by kind of change and by who made it.
class Admin::AdminChangesController < AdminAreaController
  layout "admin_area"

  def index
    @subject = User.including_deleted.find(params[:subject_id]) if params[:subject_id].present?
    @actors = AdminChange.actors
    @pagy, @changes = pagy(listed_changes.newest_first, limit: 25)
  end

  private

  # One member's changes, or everyone's with the member of each loaded for its column.
  def listed_changes
    changes = AdminChange.with_action(params[:kind]).by_actor(params[:actor_id].presence&.to_i).includes(:actor)
    @subject ? changes.about(@subject) : changes.includes(:subject)
  end
end
