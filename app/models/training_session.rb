# frozen_string_literal: true

class TrainingSession < ApplicationRecord
  include DateRangeFilterable
  include DisplayUser

  belongs_to :training, optional: true
  # The instructor, including one whose account was soft-deleted: past sessions keep their instructor.
  belongs_to :user, -> { including_deleted }, optional: true
  belongs_to :space, optional: true
  has_many :certifications
  # Every certification the session awarded, demoted ones too (certifications are active-only by default):
  # a session that awarded any, or has exams, cannot be deleted.
  has_many :awarded_certifications, -> { unscope(where: :active) }, class_name: "Certification", dependent: :restrict_with_error
  has_many :exams, dependent: :restrict_with_error
  # This used to be a has_many
  #has_many :users, through: :training_sessions_users, uniq: true
  has_and_belongs_to_many :users
  # Every trainee, deleted accounts included: what the staff pages and reports list and count.
  display_users_for :users
  belongs_to :course_name, optional: true

  validates :training, presence: true
  validates :user, presence: true
  validates :level, presence: true
  validates :space, presence: true
  validate :is_staff
  validate :locked_fields_unchanged, on: :session_edit
  # The level is one of the training levels on every write (the staff edit form sends one too).
  validate :level_allowed
  # Rules for a session a trainer opens (web form and /api/v1); see `open_by`.
  validate :training_offered_in_space, on: :session_opening
  validates :course, length: { maximum: 255 }, on: :session_opening
  before_save :check_course

  default_scope -> { order(updated_at: :desc) }

  # The years the date range filter offers, newest first, as the strings it sends: every year from the first
  # year with a session to the current one, or only the current year when there are no sessions. One query;
  # read from all sessions whatever relation it is called on.
  def self.listed_years
    first = default_scoped.unscope(:order).minimum(:created_at)&.in_time_zone&.year
    current = Date.current.year
    current.downto([first || current, current].min).map(&:to_s)
  end

  # +years+ is the list the page offers (listed_years); pass it to read it once per request.
  scope :filter_by_date_range,
        ->(range, years = listed_years) {
          case range
          when "30_days"
            where("training_sessions.created_at >= ?", 30.days.ago)
          when "90_days"
            where("training_sessions.created_at >= ?", 90.days.ago)
          when "1_year"
            where("training_sessions.created_at >= ?", 1.year.ago)
          when *years
            new_years_day = Date.new(range.to_i)
            created_on_days(new_years_day, new_years_day.end_of_year)
          else
            all
          end
        }

  # The by_* filters leave the list alone when given nothing.
  scope :by_training, ->(training_id) { where(training_id: training_id) if training_id.present? }

  scope :by_trainers, ->(trainer_id) { where(user_id: trainer_id) if trainer_id.present? }

  scope :by_course, ->(course) { where(course_name_id: course) if course.present? }

  scope :by_status,
        ->(status) {
          case status
          when "completed"
            joins(:certifications).distinct
          when "not_completed"
            left_outer_joins(:certifications).where(certifications: { id: nil })
          end
        }

  # The sessions matching the training, trainers, course_names and status entries of the admin list's filters.
  def self.filtered_by(filters)
    by_training(filters[:training])
      .by_trainers(filters[:trainers])
      .by_course(filters[:course_names])
      .by_status(filters[:status])
  end

  def is_staff
    errors.add(:user, :must_be_staff) unless user&.staff?
  end

  # Saves a new session with the rules for opening one: the training is offered in the space and the course
  # is at most 255 characters (they are not checked on other writes, which also handle older sessions).
  # Returns false, saving nothing, when `actor` may not name the session's instructor.
  def open_by(actor)
    return false unless instructor_assignable_by?(actor)

    save(context: %i[create session_opening])
  end

  # An admin may name any instructor; anyone else only themselves.
  def instructor_assignable_by?(actor)
    actor.admin? || user_id == actor.id
  end

  # Staff open sessions only in a space they may work in (User#can_work_in?); a missing space is left to validation.
  def space_workable_by?(actor)
    space.nil? || actor.can_work_in?(space)
  end

  def completed?
    certifications.any?
  end

  # Saving with `context: :session_edit` (the staff and admin edit paths) enforces the lock; other writes,
  # such as merging a duplicate trainer into another account, are not edits of the session.
  # The fields a certification copies from its session: once the session has awarded any
  # certification (demoted ones included) they can no longer change.
  LOCKED_ONCE_AWARDED = %w[training_id level user_id].freeze

  # Admins and the session's own trainer may open, change and certify it.
  def editable_by?(user)
    return false if user.id.blank?

    user.admin? || user_id == user.id
  end

  def editable?
    !awarded_certifications.exists?
  end

  # True when the attributes would change a locked field of a session that no longer allows it.
  def locked_change?(attributes)
    return false if editable?

    attributes.to_h.any? { |name, value| LOCKED_ONCE_AWARDED.include?(name.to_s) && self[name].to_s != value.to_s }
  end

  RosterResult = Struct.new(:saved, :failed_certifications, keyword_init: true) do
    def saved? = saved
  end

  # Saves the edited fields, enrols the added users and removes the dropped ones (by username), and
  # deactivates the dropped trainees' certifications of this session, all in one transaction with the
  # session row locked. When the session cannot be saved (the reason is left in `errors`) nothing else
  # is written. All or nothing: when a dropped trainee's certification cannot be deactivated, the
  # whole change is rolled back (the fields, the roster and every deactivation), `saved?` is false and
  # the users concerned are listed in `failed_certifications`.
  def update_roster(attributes, added:, dropped:, by:)
    failed = []
    saved = false
    # requires_new: the rollback below must hold even when a caller has its own transaction open.
    with_lock(requires_new: true) do
      saved = save_edits(attributes)
      failed = replace_roster(User.where(username: added), User.where(username: dropped), by) if saved
      raise ActiveRecord::Rollback if failed.any?
    end
    RosterResult.new(saved: saved && failed.empty?, failed_certifications: failed)
  end

  # `failed` lists the trainees whose certification could not be saved and `reasons` maps each of them
  # to why. `deleted_skipped` counts the enrolled accounts that are deleted.
  CertifyResult = Struct.new(:duplicates, :failed, :reasons, :self_skipped, :deleted_skipped, keyword_init: true) do
    def certified? = failed.empty?
  end

  # Certifies every enrolled user whose account is not deleted at the session level. The single implementation behind
  # Staff::TrainingSessionsController#certify_trainees and the /api/v1 certifications endpoint.
  #
  # The session row is locked for the whole check-then-create loop, so two concurrent calls
  # on the same session serialize and the second sees the first's certifications (no
  # duplicates). Users who already hold this training at this level (A5 guard,
  # Certification.held_by) are skipped and counted as duplicates.
  #
  # All or nothing: when any trainee's certification cannot be saved, none of this call's
  # certifications is kept; `failed` lists those trainees and `reasons` says why. Skipping a user who
  # already holds the certification is not a failure. Who may be a trainee is otherwise unrestricted
  # (no attendance or space check).
  #
  # The instructor (user_id, admins included) is never certified by their own session: if they
  # are among the trainees they are skipped and `self_skipped` is true. That is neither a
  # failure nor a duplicate, so `certified?` is unaffected.
  #
  # A deleted account stays enrolled and is not certified; certifying again after it is restored adds it.
  # `deleted_skipped` says how many there are, which is neither a failure nor a duplicate.
  def certify_trainees!
    duplicates = 0
    failed = {}
    self_skipped = false
    deleted_skipped = display_users.where(deleted: true).count
    # requires_new: the rollback below must hold even when a caller has its own transaction open.
    with_lock(requires_new: true) do
      # By username, so the refusals are named in the same order every time.
      users.order(:username).each do |graduate|
        if graduate.id == user_id
          self_skipped = true
        elsif Certification.held_by(graduate.id, training_id, level).exists?
          duplicates += 1
        else
          cert = Certification.new(user_id: graduate.id, training_session_id: id, level: level)
          failed[graduate] = ErrorSentences.of(cert) unless cert.save
        end
      end
      raise ActiveRecord::Rollback if failed.any?
    end
    CertifyResult.new(duplicates: duplicates, failed: failed.keys, reasons: failed, self_skipped: self_skipped,
                      deleted_skipped: deleted_skipped)
  end

  # The enrolled users, deleted accounts included, by name as staff lists of people sort them (the letters' case and
  # accents aside), then by account age. Sorts what is loaded, so a preloaded list costs no query.
  def trainees_by_name
    display_users.sort_by { |user| [StaffSpace.name_order(user.name), user.id] }
  end

  # The session's exams by the id of the user who took them, each user's oldest first.
  def exams_by_user
    exams.order(:created_at).group_by(&:user_id)
  end

  # The ids of the enrolled users, deleted accounts included, who already hold the session's training at its level
  # (Certification.held_by).
  def holder_ids
    Certification.held_by(display_user_ids, training_id, level).pluck(:user_id).to_set
  end

  # Whether the session's training has questions at the session's level, so an exam can be drawn from them.
  def questions_at_level?
    training.questions.exists?(level:)
  end

  private

  def save_edits(attributes)
    assign_attributes(attributes)
    self.course_name = CourseName.find_by(name: course) || course_name
    save(context: :session_edit)
  end

  def replace_roster(added, dropped, by)
    self.users = (users.to_a - dropped.to_a + added.to_a).uniq
    # Each deactivation locks its member's row until the whole change is stored, so they go in the house order.
    dropped.in_lock_order.filter_map do |user|
      cert = certifications.find_by(user_id: user.id)
      user if cert && !cert.deactivate(by)
    end
  end

  def level_allowed
    return if level.blank? || TrainingLevel::ALL.include?(level)

    errors.add(:level, :not_allowed, levels: TrainingLevel::ALL.join(", "))
  end

  def training_offered_in_space
    return if training.nil? || space.nil? || space.trainings.exists?(training.id)

    errors.add(:training, :not_offered_in_space)
  end

  def locked_fields_unchanged
    errors.add(:base, :locked_once_awarded) if changed.intersect?(LOCKED_ONCE_AWARDED) && !editable?
  end

  def check_course
    self.course = nil if course == "no course"
  end
end
