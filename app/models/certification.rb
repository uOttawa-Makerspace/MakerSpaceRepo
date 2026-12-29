# frozen_string_literal: true

class Certification < ApplicationRecord
  include DateRangeFilterable
  include SearchableByText

  # A certification belongs to its user even after the account was soft-deleted: the history stays complete.
  belongs_to :user, -> { including_deleted }, class_name: "User", optional: true
  belongs_to :demotion_staff, -> { including_deleted }, class_name: "User", optional: true
  belongs_to :training_session, optional: true
  has_one :proficient_project_session
  has_one :space, through: :training_session
  has_one :training, through: :training_session
  has_one :proficient_project, through: :proficient_project_session

  validates :user, presence: true
  # The random token in the public badge link; set once at creation and never changed.
  attr_readonly :share_token
  before_validation :assign_share_token, on: :create
  validates :share_token, presence: true, on: :create

  validates :level, inclusion: { in: TrainingLevel::ALL }

  default_scope -> { where(active: true) }
  scope :inactive, -> { unscoped.where(active: false) }

  # The reason recorded when revoking a project badge deactivates the certification it granted.
  BADGE_REVOKED_REASON = "Project badge revoked"

  # The reason recorded when a trainer drops a trainee from a session or revokes the session's certification.
  TRAINER_REMOVED_REASON = "Removed by the trainer"

  # Takes the certification out of use without deleting it, recording who did it and why; the row
  # and its history stay. Deactivated certifications are left out of every default query. The row is read
  # again under its lock: one already taken out of use (a demotion a moment before) keeps the reason it has,
  # which a restore looks for. True when the certification is out of use.
  def deactivate(staff, reason = TRAINER_REMOVED_REASON)
    transaction do
      lock_with_member!
      !active || update(active: false, demotion_reason: reason, demotion_staff: staff)
    end
  end

  # Applies a staff change (active, demotion_reason) and the matching flag on the user as one write:
  # a demotion records who did it and adds the demotion sentence to the user's flag message, in place of the
  # one it wrote before; a restore removes that sentence and unflags the user once the message is empty. Only
  # the two flag columns of the user change, saved without validating unrelated user fields. Raises
  # ActiveRecord::RecordInvalid, with nothing saved, when the certification cannot be saved. A demotion or a restore
  # is recorded in the user's change history with `by`; a change of the reason alone is not.
  def update_standing!(attributes, by:)
    transaction do
      lock_with_member!
      other_flags = flag_message_without_demotion
      assign_attributes(attributes)
      self.demotion_staff = by unless active
      save!
      record_standing_change(by) if saved_change_to_active?
      write_user_flags(other_flags)
    end
  end

  # Whether an active certification of the same user, training and level already exists, so
  # restoring this deactivated one would leave the user holding the same certification twice.
  def duplicate_held?
    return false if active

    training_id = training_session&.training_id || proficient_project_session&.proficient_project&.training_id
    training_id.present? && Certification.held_by(user_id, training_id, level).exists?
  end

  # Why this deactivated certification cannot be restored, as the key of a message, or nil when it can be: nothing
  # says which training it was for, or the user holds the same one already.
  def restore_refusal
    return if active
    return :restore_without_training unless training_known? && training

    :restore_duplicate if duplicate_held?
  end

  # Every certification (active or not) a user earned through approvals of any proficient project
  # of the training at the level. The project session carries no link to the order item, so user,
  # training and level identify it. A certification earned in a training session has no project
  # session and is never in this set.
  def self.for_projects(user_id, training_id, level)
    unscoped.where(
      user_id: user_id,
      id: ProficientProjectSession.where(
        proficient_project_id: ProficientProject.where(training_id: training_id, level: level).select(:id)
      ).select(:certification_id)
    )
  end

  # Inactive certifications that a badge revoke deactivated (not ones demoted by hand), the most
  # recently deactivated first. Call on a relation from .for_projects.
  def self.revoked_badges
    where(active: false, demotion_reason: BADGE_REVOKED_REASON).order(updated_at: :desc, id: :desc)
  end

  # A badge page is addressed by its share token, or by the numeric id older links use.
  # Tokens always contain a non-digit, so an all-digit key is an id.
  def self.find_for_badge_page!(key)
    key = key.to_s
    key.match?(/\A\d+\z/) ? find(key) : find_by!(share_token: key)
  end

  def self.generate_share_token
    loop do
      token = SecureRandom.urlsafe_base64(16)
      return token if token.match?(/\D/)
    end
  end

  # What a badge link carries: the token (the id only for a row that has none yet).
  def badge_param
    share_token.presence || id
  end

  ##
  # manually finds the training associated with this certification. If you know an easier way of doing this using active
  # record associations, please fix this.
  def training
    if training_session.nil?
      proficient_project_session.proficient_project.training
    else
      training_session.training
    end
  end

  ##
  # manually finds the trainer associated with this certification. If you know an easier way of doing this using active
  # record associations, please fix this.
  def trainer
    if training_session.nil?
      proficient_project_session.user
    else
      training_session.user
    end
  end

  # Active certifications a user holds for a training at a level, whichever way
  # they were earned (a training session or a proficient project).
  def self.held_by(user_id, training_id, level)
    left_joins(:training_session, proficient_project_session: :proficient_project)
      .where(user_id: user_id, level: level)
      .where(
        "training_sessions.training_id = :training_id OR proficient_projects.training_id = :training_id",
        training_id: training_id
      )
  end

  # The certification a training session grants: the active one the user already holds for the
  # session's training at the level (from any session or proficient project), else a new one, raising
  # ActiveRecord::RecordInvalid when it cannot be saved.
  def self.certify_user(training_session_id, user_id, level)
    training_id = TrainingSession.where(id: training_session_id).pick(:training_id)
    if training_id
      existing = held_by(user_id, training_id, level).first
      return existing if existing
    end
    create!(user_id:, training_session_id:, level:)
  end

  # The certification a proficient project of the training grants at the level: the active one the
  # user already holds, else the most recent one in `restore` (a relation from .for_projects) that a
  # badge revoke deactivated, which is reactivated, else a new one (raising when it cannot be saved).
  # A returned certification that is new (previously_new_record?) or reactivated
  # (saved_change_to_active?) was granted now; any other was already held.
  def self.certify_for_project(user_id, training_id, level, restore: none)
    held_by(user_id, training_id, level).first || restore_revoked(restore) || create!(user_id:, level:)
  end

  def self.restore_revoked(relation)
    cert = relation.revoked_badges.first
    cert&.tap { |c| c.update!(active: true, demotion_reason: nil, demotion_staff: nil) }
  end

  def assign_share_token
    self.share_token = self.class.generate_share_token if share_token.blank?
  end

  # The training session or the project approval that granted it; nil for an old row that names neither.
  def earned_through
    training_session || proficient_project_session
  end

  # The level it was earned at: the training session's, or its own when it was earned through a proficient project.
  def earned_level
    training_session ? training_session.level : level
  end

  def get_badge_path
    "images/badges/#{TrainingLevel.medal(earned_level)}.png"
  end

  # Loads what a list of people shows of their certifications, in the same number of queries however many there
  # are: each one's training and trainer, whether it was earned in a training session or through a proficient
  # project. Returns the people.
  def self.preload_for_people(users)
    ActiveRecord::Associations::Preloader.new(records: users, associations: :certifications).call
    preload_trainings_and_trainers(users.flat_map(&:certifications))
    users
  end

  # Loads the training and the trainer of each certification, through its session or its proficient project, in the
  # same number of queries however many there are. Returns the certifications.
  def self.preload_trainings_and_trainers(certs)
    preload_trainings(certs)
    preload_by_origin(certs, :user, :user)
    certs
  end

  # The user's highest certification in each training they hold one for, with the training and
  # trainer each one shows loaded together.
  def self.highest_certifications(user_id)
    highest = certifications_with_training(user_id).group_by { |cert| cert.training.id }.values.map { |certs| highest_of(certs) }
    preload_by_origin(highest, :user, :user)
    highest
  end

  # The user's certifications with each one's training loaded: through the training session, or
  # through the proficient project for a certification earned there.
  def self.certifications_with_training(user_id)
    certs = User.including_deleted.find(user_id).certifications.to_a
    preload_by_origin(certs, :training, { proficient_project: :training })
    certs
  end
  private_class_method :certifications_with_training

  def self.preload_by_origin(certs, from_session, from_project_session)
    from_session_records, from_project_records = certs.partition(&:training_session_id)
    ActiveRecord::Associations::Preloader.new(records: from_session_records, associations: { training_session: from_session }).call
    ActiveRecord::Associations::Preloader.new(records: from_project_records, associations: { proficient_project_session: from_project_session }).call
  end
  private_class_method :preload_by_origin

  # Of the certifications of one training: Advanced wins (the last one), then Intermediate over a
  # first Beginner, else the first.
  def self.highest_of(certs)
    highest = certs.first
    certs.each do |cert|
      highest = cert if highest.level == "Beginner" && cert.level == "Intermediate"
      highest = cert if cert.level == "Advanced"
    end
    highest
  end
  private_class_method :highest_of

  # Inactive certifications whose user name, training name (either language) or demotion reason
  # contains the text, whether earned in a training session or through a proficient project.
  # Each is listed once: a project approved again after a revoke adds a second session to the same certification.
  def self.filter_by_attribute(value)
    return inactive if value.blank?

    matching = inactive.joins(:user).with_training
      .matching_text(value, "demotion_reason", "users.name", "trainings.name_en", "trainings.name_fr")
    inactive.where(id: matching.select(:id))
  end

  # Certifications with their training known in SQL, whether earned in a training session or
  # through a proficient project.
  scope :with_training,
        -> do
          left_joins(:training_session, proficient_project_session: :proficient_project).joins(
            "INNER JOIN trainings ON trainings.id = " \
              "COALESCE(training_sessions.training_id, proficient_projects.training_id)"
          )
        end

  # The top-level certifications of each training (all of them when several share that level),
  # whether earned in a training session or through a proficient project. A certification
  # whose training cannot be found is left out.
  def self.highest_level
    certs = all.to_a
    preload_trainings(certs)
    by_training = certs.select(&:training_known?).group_by(&:training)
    by_training.reject { |training, _| training.nil? }.flat_map { |_, held| top_ranked(held) }
  end

  def self.top_ranked(held)
    ranks = held.map(&:rank)
    top = ranks.compact.max
    top ? held.select { |c| c.rank == top } : []
  end
  private_class_method :top_ranked

  # Loads the training of each certification, through its session or its proficient project. The empty session of a
  # project certification is marked loaded too (no query), since #training looks at it first.
  def self.preload_trainings(certs)
    by_session, by_project = certs.partition(&:training_session_id)
    ActiveRecord::Associations::Preloader.new(records: by_session, associations: { training_session: :training }).call
    ActiveRecord::Associations::Preloader.new(
      records: by_project,
      associations: [:training_session, { proficient_project_session: { proficient_project: :training } }]
    ).call
  end

  # A certification ranks by the level it was earned at.
  # A level outside Beginner, Intermediate and Advanced has no rank.
  def rank
    TrainingLevel.rank(earned_level)
  end

  def training_known?
    training_session_id.present? || proficient_project_session&.proficient_project.present?
  end

  # The name of the training behind the certification, in the current language.
  def name
    training.localized_name
  end

  def get_name_en
    if training_session.nil?
      proficient_project_session.proficient_project.training.name_en
    else
      training_session.training.name_en
    end
  end

  def get_name_fr
    if training_session.nil?
      proficient_project_session.proficient_project.training.name_fr
    else
      training_session.training.name_fr
    end
  end

  def get_skill_id
    if training_session.nil?
      proficient_project_session.proficient_project.training.skill_id
    else
      training_session.training.skill_id
    end
  end

  private

  # The member's row first (the house order of locks), then this one. Both are read again, so a flag added or a
  # demotion or restore sent at the same moment is seen. An old row may name no member.
  def lock_with_member!
    user&.lock!(User::GUARD_LOCK_MODE)
    lock!
  end

  def record_standing_change(by)
    action = active ? :certification_restored : :certification_demoted
    user.record_change!(action, by, certification_id: id)
  end

  def demotion_sentence(name, reason)
    "; This user was demoted in '#{name}' because '#{reason}'"
  end

  # The user's flag message without the one sentence this certification's demotion wrote: a second certification
  # demoted in the same training for the same reason keeps its own. The sentence names the training in the
  # language of the admin who demoted, so it is looked for in both.
  def flag_message_without_demotion
    message = user.flag_message.to_s
    return message if active

    sentences = [training.name_en, training.name_fr].map { |name| demotion_sentence(name, demotion_reason) }
    message.sub(sentences.find { |sentence| message.include?(sentence) }.to_s, "")
  end

  def write_user_flags(other_flags)
    user.assign_attributes(active ? cleared_flag(other_flags) : demotion_flag(other_flags))
    user.save!(validate: false)
  end

  def cleared_flag(other_flags)
    { flag_message: other_flags, flagged: other_flags.blank? ? false : user.flagged }
  end

  def demotion_flag(other_flags)
    { flag_message: other_flags + demotion_sentence(training.localized_name, demotion_reason), flagged: true }
  end
end
