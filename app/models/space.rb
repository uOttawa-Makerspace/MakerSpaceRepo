# frozen_string_literal: true

class Space < ApplicationRecord
  has_many :pi_readers
  has_many :keys, dependent: :restrict_with_error
  has_many :key_requests, dependent: :restrict_with_error
  has_many :contact_infos, dependent: :restrict_with_error
  has_many :events, dependent: :restrict_with_error
  has_many :kiosk_sign_events, dependent: :restrict_with_error
  has_many :tap_box_logs, dependent: :restrict_with_error
  # Trainings that name this space in trainings.space_id; :trainings below is the list of those it offers.
  has_many :linked_trainings, class_name: "Training", inverse_of: false, dependent: :restrict_with_error
  has_many :walk_in_safety_sheets
  has_many :lab_sessions
  has_many :visitors, -> { distinct }, through: :lab_sessions, source: :user
  has_and_belongs_to_many :trainings
  has_many :training_sessions
  has_many :certifications, through: :training_sessions
  has_many :volunteer_tasks
  has_many :popular_hours, dependent: :destroy
  has_many :shadowing_hours, dependent: :restrict_with_error
  has_many :users_with_current_space, -> { including_deleted }, class_name: "User"
  has_many :staff_spaces, dependent: :destroy
  has_many :shifts, dependent: :restrict_with_error
  has_many :sub_spaces, dependent: :destroy
  has_many :sub_space_bookings, through: :sub_spaces
  has_many :staff_needed_calendars, dependent: :destroy
  has_many :space_manager_joins, dependent: :destroy
  has_many :space_managers, through: :space_manager_joins, source: :user
  has_many :staff, through: :staff_spaces, source: :user

  # A space with user history cannot be deleted: walk-in safety sheets, lab sessions, training sessions (with
  # their certifications and exams), volunteer tasks (with their hours) and sub space bookings feed reports and
  # course records. Nor can a space that is still the current space of a user (users.space_id): that column is
  # left as it is. Contact entries, events, staff shifts, shadowing hours, kiosk sign-ins, card reader logs and
  # trainings that point at the space keep it too, as do keys and key requests: a regular key reads its space's
  # keycode. The delete is refused with an explanation instead. The check runs before anything is destroyed
  # (prepend), so the sub spaces are not taken along with their bookings.
  BLOCKING_ASSOCIATIONS = %i[
    walk_in_safety_sheets lab_sessions training_sessions volunteer_tasks sub_space_bookings users_with_current_space
    contact_infos events shadowing_hours kiosk_sign_events tap_box_logs linked_trainings keys key_requests shifts
  ].freeze
  REFUSAL_KEY = :"restrict_dependent_destroy.has_many"
  before_destroy :refuse_deletion_while_history_exists, prepend: true

  validates :name,
            presence: true,
            uniqueness: { case_sensitive: false }

  # Dropdown options as [name, id] pairs, sorted by name like the other space lists.
  def self.options = order(:name).pluck(:name, :id)

  # The records this space still has, as the associations that block its deletion. Empty when it can be deleted.
  def blocking_records
    BLOCKING_ASSOCIATIONS.select { |association| public_send(association).exists? }
  end

  # Why this space cannot be deleted, one message per kind of history, built the way restrict_with_error builds its
  # message (the same key and association names, so model-scoped overrides and the locale apply).
  def deletion_refusals
    blocking_records.map { |association| errors.generate_message(:base, REFUSAL_KEY, record: refusal_record_name(association)) }
  end

  # Visits keep their user after the account is soft-deleted, so the rosters below leave deleted
  # users out explicitly: they are not listed as in, or recently in, a space. The join reads the
  # user's deleted flag in the same query (the association itself reaches deleted users).
  def signed_in_users
    visible_lab_sessions
      .merge(LabSession.active)
      .order(sign_out_time: :desc)
      .map(&:user)
      .uniq
  end

  # The same people as signed_in_users, as a User relation (the API lists them with their
  # certifications and avatars loaded). Soft-deleted accounts are left out by the User default scope.
  def signed_in_users_relation
    User.where(id: lab_sessions.active.where.not(user_id: nil).select(:user_id))
  end

  # For tables that show each user's previous visit.
  def signed_in_users_with_history
    with_visit_history(signed_in_users)
  end

  # Those who left the space and are not in it now, the most recent first, loaded with what their
  # rows read: each user's visits (all of them: the dashboard rows name the previous visit, in any
  # space) and membership.
  def recently_signed_out_users
    users =
      visible_lab_sessions
        .merge(LabSession.ended)
        .where.not(user_id: lab_sessions.active.where.not(user_id: nil).select(:user_id))
        .order(sign_out_time: :asc, id: :asc)
        .last(20)
        .map(&:user)
        .uniq
    with_visit_history(users)
    preload_row_memberships(users)

    users.sort_by { |user| user.latest_lab_session_in(self).values_at(:sign_out_time, :id) }.reverse
  end

  def visible_lab_sessions
    lab_sessions.includes(:user).where(users: { deleted: false })
  end
  private :visible_lab_sessions

  # The users (a relation or a list) loaded with everything a signed-in row reads, in a fixed
  # number of queries: their visits, their certifications with each training and, outside the CEED
  # space, the spaces that training is given in (which decide whether a certification is listed),
  # the trainer of each listed certification, and, in a space that asks for a walk-in safety
  # sheet, their sheets. A certification earned through a proficient project reaches its training
  # through that project. Also their memberships (see preload_row_memberships) and, in the
  # Makerspace, their printers in use. Returns the list, the latest to sign in here first.
  def with_signed_in_row_data(users)
    users = users.to_a
    associations = [:lab_sessions, { certifications: { training_session: row_training_associations } }]
    associations << :walk_in_safety_sheets if needs_walk_in_safety_sheet?
    associations << :printer_sessions_in_use if makerspace?
    preload_row_data(users, associations)
    preload_row_memberships(users)
    project_certifications = users.flat_map(&:certifications).select { |certification| certification.training_session.nil? }
    preload_row_data(project_certifications, proficient_project_session: { proficient_project: row_training_associations })
    listed = users.flat_map { |user| user.certifications_in(self) }.partition { |certification| certification.training_session }
    preload_row_data(listed.first, training_session: :user)
    preload_row_data(listed.last, proficient_project_session: :user)
    newest_sign_in_first(users)
  end

  # By the sign-in time of each one's newest visit here, of those loaded.
  def newest_sign_in_first(users)
    users.sort_by do |user|
      visit = user.latest_lab_session_in(self)
      [visit.sign_in_time.to_i, visit.id]
    end.reverse
  end
  private :newest_sign_in_first

  # What a row's membership label reads: each user's memberships and the tier of the active one.
  def preload_row_memberships(users)
    preload_row_data(users, [:memberships])
    preload_row_data(users.filter_map(&:active_membership), :membership_tier)
  end
  private :preload_row_memberships

  def row_training_associations
    ceed? ? :training : { training: :spaces }
  end
  private :row_training_associations

  def preload_row_data(records, associations)
    ActiveRecord::Associations::Preloader.new(records: records, associations: associations).call
  end
  private :preload_row_data

  # The unlinked cards offered to the rows of these users who have no card
  # (Rfid.recent_unset_with_space, the cards seen in this space first); none, and no query, when
  # every user has a card. Reads each user's card, so preload :rfid.
  def unlinked_cards_for(users)
    return [] if users.all?(&:rfid)

    Rfid.recent_unset_with_space(first_space: self)
  end

  # Loads each listed user's visits.
  def with_visit_history(users)
    preload_row_data(users, [:lab_sessions])
    users
  end
  private :with_visit_history

  # Saves a new space together with its popular hour rows in one transaction, so a space is never left without
  # them. Returns whether it saved; a validation failure, or a failed insert (reported, and added to the errors),
  # stores nothing.
  def save_with_popular_hours
    transaction do
      next false unless save

      create_popular_hours
      true
    end
  rescue ActiveRecord::ActiveRecordError => e
    HandledError.report(e, source: "space.save_with_popular_hours")
    errors.add(:base, :popular_hours_not_created)
    false
  end

  # One row per weekday and hour for the space; does nothing when it already has its rows, so it is safe to run
  # twice.
  def create_popular_hours
    return if popular_hours.exists?

    now = Time.current
    records = (0..6).flat_map do |weekday|
      (0..23).map { |hour| { space_id: id, hour: hour, day: weekday, created_at: now, updated_at: now } }
    end
    PopularHour.insert_all(records)
  end

  def makerspace?
    name.eql?("Makerspace")
  end

  def ceed?
    name.eql?("CEED")
  end

  def jmts?
    name.eql?("JMTS")
  end

  # FIXME: This should be a checkbox somewhere
  def needs_walk_in_safety_sheet?
    name.eql?("Brunsfield Centre") || name.eql?("MTC")
  end

  def assigned_color
    colors = [
      [230, 25, 75], # #e6194b
      [60, 180, 75], # #3cb44b
      [255, 225, 25], # #ffe119
      [67, 99, 216], # #4363d8
      [245, 130, 49], # #f58231
      [145, 30, 180], # #911eb4
      [70, 240, 240], # #46f0f0
      [240, 50, 230], # #f032e6
      [128, 128, 0], # #808000
      [0, 128, 128] # #008080
    ]
    colors[id % colors.size]
  end

  def assigned_color_hex
    format("#%02x%02x%02x", *assigned_color)
  end

  # Black or white, whichever reads better on the assigned colour. White wins only when the colour's relative
  # luminance is below the point where black and white give the same contrast ratio (about 0.179).
  def assigned_color_text
    linear = assigned_color.map { |c| c / 255.0 }.map { |c| c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4 }
    luminance = (0.2126 * linear[0]) + (0.7152 * linear[1]) + (0.0722 * linear[2])
    luminance < 0.179 ? "#ffffff" : "#000000"
  end

  private

  def refusal_record_name(association)
    self.class.human_attribute_name(association).downcase
  end

  # Locks the space first, so a record another request is saving for it is waited for and seen.
  def refuse_deletion_while_history_exists
    Space.lock.where(id: id).pick(:id)
    history = blocking_records
    return if history.empty?

    history.each { |association| errors.add(:base, REFUSAL_KEY, record: refusal_record_name(association)) }
    throw :abort
  end
end
