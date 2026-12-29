# frozen_string_literal: true

# One change an admin (or, for booking access, a staff member) made to a member's account: who was changed
# (subject), who changed it (actor; nil for a change made by the system or from the console), what kind of change
# (action), the changed ids and values (details: a role before and after, the spaces added and removed with the
# name each had then, the membership or request concerned; a task and the hours before and after; the texts of
# the flags added or removed) and when. Written through User#record_change! by the model method that makes the
# change, in its transaction, so a refused or rolled-back change leaves no row, and only when something changed.
# Never edited. Kept indefinitely (doc/maintenance.md).
class AdminChange < ApplicationRecord
  # The database checks the same list (admin_changes_action_check); a new action needs a migration too.
  ACTIONS = %w[
    role_changed spaces_changed
    account_deactivated account_reactivated account_locked account_unlocked account_deleted account_restored
    booking_access_approved booking_access_declined booking_access_revoked
    membership_granted membership_revoked
    certification_demoted certification_restored
    volunteer_hours_corrected
    flag_added flag_removed
  ].freeze

  # Deleted accounts included: their history stays readable.
  belongs_to :subject, -> { including_deleted }, class_name: "User", inverse_of: :admin_changes
  belongs_to :actor, -> { including_deleted }, class_name: "User", optional: true, inverse_of: false

  validates :action, inclusion: { in: ACTIONS }

  # Append-only: Active Record refuses to update or destroy a saved change (ActiveRecord::ReadOnlyRecord). delete_all,
  # update_all and SQL bypass this; the foreign keys keep a member with history from being deleted.
  def readonly? = persisted? || super

  scope :newest_first, -> { order(occurred_at: :desc, id: :desc) }
  # The list filters: a blank value filters nothing.
  scope :with_action, ->(action) { where(action: action) if action.present? }
  scope :by_actor, ->(actor_id) { where(actor_id: actor_id) if actor_id.present? }

  # The users who have made a recorded change, deleted accounts included, by name: the choices of the actor filter.
  def self.actor_users
    User.including_deleted.where(id: where.not(actor_id: nil).select(:actor_id)).by_name
  end

  # The change in words, e.g. "Role changed from staff to admin".
  def description
    I18n.t("admin_changes.actions.#{action}", **description_values)
  end

  private

  def description_values
    case action
    when "role_changed" then { from: role_name(details["from"]), to: role_name(details["to"]) }
    when "spaces_changed" then { added: space_names(details["added"]), removed: space_names(details["removed"]) }
    when "flag_added", "flag_removed" then flag_values
    else details.symbolize_keys
    end
  end

  # The flag texts as one list, and how many there are, for the singular or the plural.
  def flag_values
    flags = Array(details["flags"])
    { flags: flags.join("; "), count: flags.size }
  end

  def role_name(role)
    role.presence || I18n.t("admin_changes.no_role")
  end

  # The names stored with the change; no query.
  def space_names(spaces)
    return I18n.t("admin_changes.none") if spaces.blank?

    spaces.pluck("name").join(", ")
  end
end
