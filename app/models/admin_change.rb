# frozen_string_literal: true

# One change an admin (or, for booking access, a staff member) made to a member's account: who was changed
# (subject), who changed it (actor; nil for a change made by the system or from the console), what kind of change
# (action), the changed ids and values (details: a role before and after, the space ids added and removed, the
# membership or request concerned) and when. Written by the model method that makes the change, in its
# transaction, so a refused or rolled-back change leaves no row, and only when something changed. Never edited.
# Kept indefinitely (doc/maintenance.md).
class AdminChange < ApplicationRecord
  # The database checks the same list (admin_changes_action_check); a new action needs a migration too.
  ACTIONS = %w[
    role_changed spaces_changed
    account_deactivated account_reactivated account_locked account_unlocked account_deleted account_restored
    booking_access_approved booking_access_declined booking_access_revoked
    membership_granted membership_revoked
    certification_demoted certification_restored
  ].freeze

  # Deleted accounts included: their history stays readable.
  belongs_to :subject, -> { including_deleted }, class_name: "User", inverse_of: false
  belongs_to :actor, -> { including_deleted }, class_name: "User", optional: true, inverse_of: false

  validates :action, inclusion: { in: ACTIONS }

  # Append-only by convention: a saved change cannot be updated or destroyed through ActiveRecord, but delete_all
  # and raw SQL bypass this.
  def readonly? = persisted? || super

  scope :newest_first, -> { order(occurred_at: :desc, id: :desc) }
  scope :about, ->(user) { where(subject_id: user.id) }
  # The list filters: a blank value filters nothing.
  scope :with_action, ->(action) { action.present? ? where(action: action) : all }
  scope :by_actor, ->(actor_id) { actor_id.present? ? where(actor_id: actor_id) : all }

  # Records one change, in the caller's transaction. `details` are ids and changed values only.
  def self.record!(action, subject:, actor:, **details)
    create!(action: action.to_s, subject: subject, actor: actor, details: details, occurred_at: Time.current)
  end

  # Everyone who has made a recorded change, by name, for the actor filter.
  def self.actors
    User.including_deleted.where(id: where.not(actor_id: nil).select(:actor_id)).order(:name, :id)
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
    else details.symbolize_keys
    end
  end

  def role_name(role)
    role.presence || I18n.t("admin_changes.no_role")
  end

  # A space deleted since keeps its id in the history.
  def space_names(ids)
    return I18n.t("admin_changes.none") if ids.blank?

    names = Space.where(id: ids).pluck(:id, :name).to_h
    ids.map { |id| names.fetch(id, "##{id}") }.join(", ")
  end
end
