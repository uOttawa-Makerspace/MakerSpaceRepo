# frozen_string_literal: true

class VolunteerTask < ApplicationRecord
  include Ownable
  include Translatable
  include RemovableAttachments

  class EditRefused < StandardError; end

  # The title and description as volunteers read them: French on French pages and in French mail
  # when set, English otherwise.
  translates :title, :description, prefix: "localized_", bare_en: true

  belongs_to :user, optional: true
  belongs_to :space, optional: true
  # A task with stored hours is never deleted: the check below refuses first, with a message.
  has_many :volunteer_hours, dependent: :restrict_with_exception
  has_many :volunteer_task_joins, dependent: :destroy
  # The staff and admins now on the task: the ones the task list names as responsible.
  has_many :responsible_staff_joins, -> { joined.where(user_type: %w[Staff Admin]) }, class_name: "VolunteerTaskJoin"
  has_many :require_trainings, dependent: :destroy
  has_many :volunteer_task_requests, dependent: :destroy
  has_many :cc_moneys, dependent: :destroy
  has_many :photos, dependent: :destroy

  # Stored hours and awarded CC are kept: a task that has either cannot be deleted. The check runs before
  # anything is destroyed (prepend), so no joins or requests are taken along.
  before_destroy :refuse_deletion_while_hours_or_cc_exist, prepend: true

  validate :validate_photos
  # The task forms save in the :task_form context: a task's hours must be more than 0 when it is
  # created or edited there. Other updates (completing a task) and stored tasks are not checked.
  validates :hours, numericality: { greater_than: 0 }, on: %i[create task_form]

  # What the task forms offer: a title, a whole number of CC of 0 or more, at least 1 seat, and a status
  # of open or completed.
  STATUSES = %w[open completed].freeze
  validates :title, presence: true
  validates :cc, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :joins, numericality: { only_integer: true, greater_than_or_equal_to: 1 }
  validates :status, inclusion: { in: STATUSES }

  # Whether the user may mark the task complete: staff, or the user who created it.
  def completable_by?(user)
    owned_or_staffed_by?(user)
  end

  # A volunteer hour row, approved or not, or a CC money row belongs to the task.
  def hours_or_cc?
    volunteer_hours.exists? || cc_moneys.exists?
  end

  # Applies a whole task form (a new task or an edit) as one unit: the task's attributes, its required
  # trainings and its joins. Any step that fails undoes every step, leaves the reason in errors and
  # returns false. `joins` takes :add_staff, :add_volunteers, :remove_staff and :remove_volunteers
  # (lists of user ids). `by` is the user making the edit.
  def update_from_form(attributes, by:, certification_ids: [], joins: {})
    transaction do
      assign_attributes(attributes)
      save!(context: :task_form)
      replace_certifications(certification_ids)
      add_joins(joins[:add_staff], "staff", staff: true)
      add_joins(joins[:add_volunteers], "volunteer", staff: false)
      Array(joins[:remove_staff]).each { |user_id| remove_staff(user_id, by: by) }
      Array(joins[:remove_volunteers]).each { |user_id| remove_join(user_id, "volunteer", by: by) }
    end
    true
  rescue ActiveRecord::RecordInvalid => e
    errors.add(:base, ErrorSentences.of(e.record)) unless e.record.equal?(self)
    false
  rescue EditRefused => e
    errors.add(:base, e.message)
    false
  end

  # Removes one user from the task on its own (the task page's remove forms, or a user leaving):
  # the same removal as the edit form, with the same creator handover. Returns false and leaves the
  # reason in errors when the user is not on the task or is the creator with nobody to take over.
  def remove_user(user_id, by:)
    transaction { remove_staff(user_id, "user", by: by) }
    true
  rescue EditRefused => e
    errors.add(:base, e.message)
    false
  end

  def delete_all_certifications
    require_trainings.destroy_all
  end

  def create_certifications(certification_ids)
    certification_ids.each do |certification_id|
      require_trainings.create(training_id: certification_id)
    end
  end

  private

  def refuse!(key, **options)
    raise EditRefused, I18n.t(key, scope: "activerecord.errors.models.volunteer_task.edit_refused", **options)
  end

  def replace_certifications(certification_ids)
    ids = Array(certification_ids).compact_blank
    refuse!(:training_missing) unless Training.where(id: ids).count == ids.uniq.size
    delete_all_certifications
    create_certifications(ids)
  end

  def add_joins(user_ids, label, staff:)
    user_ids = Array(user_ids)
    users = User.where(id: user_ids).index_by(&:id)
    id_type = User.type_for_attribute("id")
    user_ids.each do |user_id|
      user = users[id_type.cast(user_id)]
      refuse!(:"add_not_found.#{label}") unless user
      join = volunteer_task_joins.build(user: user, user_type: staff ? VolunteerTaskJoin.user_type_for(user) : "Volunteer", active: true)
      join.save || raise(ActiveRecord::RecordInvalid, join)
    end
  end

  # A removed user's joins are kept as history: left when the user ends their own, removed when someone
  # else does.
  def remove_join(user_id, label, by:)
    joins = volunteer_task_joins.joined.where(user_id: user_id).to_a
    refuse!(:"remove_not_on_task.#{label}") if joins.empty?
    ending = by.id == user_id.to_i ? :left : :removed
    joins.each { |join| join.finish!(ending, by: by) }
  rescue VolunteerTaskJoin::NotJoined
    # Someone else ended a join between the lookup and the change: the user is no longer on the task.
    refuse!(:"remove_not_on_task.#{label}")
  end

  # The task's creator can only leave when another joined user can take over as creator.
  def remove_staff(user_id, label = "staff", by:)
    if self.user_id == user_id.to_i
      successor = volunteer_task_joins.joined.where.not(user_id: user_id).order(:id).first
      refuse!(:no_successor) unless successor
      update!(user_id: successor.user_id)
    end
    remove_join(user_id, label, by: by)
  end

  def refuse_deletion_while_hours_or_cc_exist
    return unless hours_or_cc?

    errors.add(:base, :hours_or_cc_cannot_delete)
    throw :abort
  end

  def validate_photos
    errors.add(:photos, :too_many) if photos.count > 5
  end
end
