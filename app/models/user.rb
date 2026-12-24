# frozen_string_literal: true

class User < ApplicationRecord
  # `deactivated_at` (NULL = not deactivated) changes only through deactivate!/reactivate!
  # (token_version bump, last-admin guard). Assigning it on a persisted user raises
  # ActiveRecord::ReadonlyAttributeError (config.active_record.raise_on_assign_to_attr_readonly).
  # The legacy `active` column is read-only history (the 2021-22 dormancy snapshot, kept
  # for reporting): it is not the deactivation state and nothing writes it, so it is
  # readonly too.
  attr_readonly :deactivated_at, :active
  include BCrypt
  include ActiveModel::Serialization
  include UoengConcern
  include TrainingProgress
  include YearOfStudy
  include UottawaAffiliation
  include SniffedUploadValidation
  include DateRangeFilterable
  include SearchableByText
  include MailedLinks
  include EmailRequests
  include Flaggable

  # ============================================
  # Constants
  # ============================================
  
  MAX_AUTH_ATTEMPTS = 5
  LOCK_DURATION = 5.minutes

  GENDERS = [
    'Male',
    'Female',
    'Other',
    'Prefer not to specify',
    'unknown'
  ].freeze

  FACULTIES = [
    'Engineering',
    'Social Sciences',
    'Education',
    'Arts',
    'Medicine',
    'Law',
    'Civil Law',
    'Common Law',
    'Health Sciences',
    'Science',
    'Telfer School of Management'
  ].freeze

  FACULTY_TRANSLATIONS = {
    'Arts' => 'Arts',
    'Éducation' => 'Education',
    'Génie' => 'Engineering',
    'Sciences de la santé' => 'Health Sciences',
    'Droit civil' => 'Civil Law',
    'Droit commun' => 'Common Law',
    'Droit' => 'Law',
    'Médecine' => 'Medicine',
    'Sciences' => 'Science',
    'Sciences sociales' => 'Social Sciences',
    'École de gestion Telfer' => 'Telfer School of Management'
  }.freeze

  ROLES = %w[regular_user admin staff volunteer].freeze
  # Roles an admin may assign from the admin screen or the API, in display order.
  ASSIGNABLE_ROLES = %w[admin staff regular_user volunteer].freeze
  # Roles an admin may preview the site as (RolePreview).
  PREVIEWABLE_ROLES = %w[staff regular_user].freeze

  # Raised by User.change_roles! when the change would leave no usable admin.
  class LastAdminError < StandardError; end

  # Raised by User.assign_spaces_to! when a space does not exist; `user` is the staff member it was meant for.
  class SpacesNotAssignedError < StandardError
    attr_reader :user

    def initialize(user)
      @user = user
      super("No spaces were changed: a space chosen for #{user.name} does not exist.")
    end
  end

  # Raised by User.delete_account! when the acting user is no longer an admin.
  class NotAdminError < StandardError; end

  # The one wording, used by the admin UI and the API.
  LAST_ADMIN_MESSAGE = "You cannot remove the last admin."
  LAST_ADMIN_LOCK_MESSAGE = "You cannot lock the last admin."

  # A user's last sign in is the newest sign_in_time of their lab sessions (nil when they never signed in).
  # The admin lists sort by this SQL and show it through with_last_sign_in, so both use the same value.
  LAST_SIGN_IN_SQL = "(SELECT MAX(lab_sessions.sign_in_time) FROM lab_sessions WHERE lab_sessions.user_id = users.id)"

  ACCOUNT_IDENTITIES = %w[
    undergrad
    international_undergrad
    grad
    international_grad
    faculty_member
    staff_member
    community_member
  ].freeze

  IDENTITIES = (ACCOUNT_IDENTITIES + %w[unknown]).freeze

  STUDENT_IDENTITIES = %w[
    grad
    undergrad
    international_grad
    international_undergrad
  ].freeze

  INTERNAL_IDENTITIES = (%w[faculty_member staff_member] + STUDENT_IDENTITIES).freeze

  ALLOWED_AVATAR_TYPES = %w[image/jpeg image/png image/webp image/gif].freeze
  MAX_AVATAR_SIZE = 5.megabytes

  # ============================================
  # Associations
  # ============================================
  
  belongs_to :space, optional: true
  
  has_one :rfid, dependent: :restrict_with_error
  has_one :key_request, class_name: 'KeyRequest', dependent: :destroy
  has_one :key_certification, dependent: :destroy
  # The avatar is shown as a small circle in the page header and as a larger picture elsewhere (profile, settings,
  # home page); each is a variant made from the upload (see ImageVariants), so a page never loads the full-size file.
  has_one_attached :avatar do |attachable|
    attachable.variant :icon, ImageVariants.webp(128, 128)
    attachable.variant :portrait, ImageVariants.webp(880, 880)
  end
  
  has_many :upvotes, dependent: :destroy
  has_many :comments, dependent: :destroy
  has_many :owned_repositories, class_name: 'Repository', dependent: :destroy
  has_many :likes
  # Visit, certification, training and printer session history is never deleted with the account: deleting an
  # account only hides the user (see #soft_delete!), and reports read this history for deleted users too.
  has_many :certifications, class_name: 'Certification'
  # No dependent: :destroy here or on the history above: a hard delete of a user who has history
  # is refused by the foreign keys, on purpose.
  has_many :demotion_staff,
           class_name: 'Certification',
           foreign_key: 'demotion_staff_id'
  has_many :lab_sessions
  has_many :tap_box_logs # history: see the note above :certifications
  has_many :project_proposals
  has_many :project_joins, dependent: :destroy
  has_many :printer_sessions # history: see the note above :certifications

  # The printer sessions this user has in use, oldest first, with their printer loaded (the staff dashboard's
  # Assigned Printers column). An association, so that column preloads them for all its rows.
  has_many :printer_sessions_in_use,
           -> { where(in_use: true).includes(printer: :printer_type).order(:id) },
           class_name: "PrinterSession",
           inverse_of: :user,
           dependent: nil

  has_many :volunteer_hours
  has_many :volunteer_tasks
  has_many :volunteer_task_joins
  has_many :training_sessions # Direct, points to trainer
  has_many :announcements
  has_many :questions
  has_many :exams
  has_many :exam_responses, through: :exams
  has_many :volunteer_task_requests
  # Who cancelled an order is kept: a user who cancelled orders cannot be hard-deleted (a user is soft-deleted).
  has_many :cancelled_orders, class_name: "Order", foreign_key: :cancelled_by_id, inverse_of: :cancelled_by,
                              dependent: :restrict_with_error
  has_many :cc_moneys, dependent: :destroy
  has_many :programs, dependent: :destroy
  has_many :orders, dependent: :destroy
  # Items of cancelled orders are not the user's (they give no access).
  has_many :order_items, -> { merge(Order.standing) }, through: :orders

  # The user's open (In progress) shop cart: their latest order when it is still in progress, else nil.
  def open_cart
    cart = orders.last
    cart if cart&.in_progress?
  end
  has_many :project_kits, dependent: :destroy
  has_many :learning_module_tracks
  has_many :shadowing_hours
  has_many :staff_spaces, dependent: :destroy
  has_many :staff_availabilities, dependent: :destroy
  has_many :job_orders, dependent: :destroy
  has_many :job_order_statuses
  has_many :coupon_codes, dependent: :destroy
  has_many :key_transactions, dependent: :destroy
  has_many :keys, class_name: 'Key'
  has_many :team_memberships, dependent: :destroy
  has_many :teams, through: :team_memberships
  has_many :space_manager_joins, dependent: :destroy
  has_many :supervised_spaces, through: :space_manager_joins, source: :space
  has_many :spaces, through: :staff_spaces
  # Booking access requests this user made, the ones this user (as staff) approved, and the ones
  # this user answered (approved, declined or revoked).
  has_many :user_booking_approvals, inverse_of: :user
  # The change history of this account (record_change!). Kept for good: an account with history is never destroyed.
  has_many :admin_changes, foreign_key: :subject_id, inverse_of: :subject, dependent: :restrict_with_exception
  has_many :approved_booking_requests, class_name: 'UserBookingApproval', foreign_key: :staff_id, inverse_of: :staff
  has_many :decided_booking_requests, class_name: 'UserBookingApproval', foreign_key: :decided_by_id,
                                      inverse_of: :decided_by
  has_many :printer_issues, inverse_of: :reporter
  has_many :locker_rentals, foreign_key: 'rented_by'
  has_many :staff_unavailabilities
  has_many :staff_external_unavailabilities, dependent: :destroy
  has_many :walk_in_safety_sheets
  has_many :memberships, dependent: :destroy
  # History, read by the admin user inspection: see the note above :certifications.
  has_many :sub_space_bookings
  has_many :help_requests, class_name: 'Help'
  
  has_and_belongs_to_many :repositories
  # Cleanup only: removes shifts_users join rows on destroy (Shift is retired).
  has_and_belongs_to_many :shifts
  
  accepts_nested_attributes_for :repositories

  # ============================================
  # Validations
  # ============================================

  validates :avatar,
            file_content_type: {
              allow: ALLOWED_AVATAR_TYPES,
              if: -> { avatar.attached? }
            }

  # also check what the bytes are (no filename/declared-type fallback) and cap the size
  validates_sniffed_upload :avatar,
                           allow: ALLOWED_AVATAR_TYPES,
                           max_size: -> { MAX_AVATAR_SIZE },
                           name_fallback: false

  validates :name,
            presence: true,
            length: { maximum: 50 },
            format: {
              without: /[<>&"]/,
              message: :special_html_characters
            }

  validates :username,
            presence: true,
            uniqueness: { case_sensitive: false },
            format: { with: /\A[a-zA-ZÀ-ÿ\d]*\z/ },
            length: { maximum: 20 }

  # Only checked when the username is set or changed, so existing users are unaffected.
  validate :username_not_reserved, if: :will_save_change_to_username?

  validates :email,
            presence: true,
            on: :create,
            uniqueness: { case_sensitive: false },
            email: true

  # A changed address must still have the shape of an address; the provider-typo
  # hint is for sign-up only. Unchanged addresses are not checked, so existing
  # users with an odd stored address can still save other fields.
  validates :email, email: { typo_check: false }, on: :update, if: :will_save_change_to_email?

  validates :how_heard_about_us, 
            length: { maximum: 250 }

  validates :read_and_accepted_waiver_form,
            inclusion: { in: [true] },
            on: :create

  validates :password, confirmation: true, presence: true

  # The strength rules (nobspw) are for a PLAINTEXT password. The column holds a
  # bcrypt hash, which can contain a word of the name/email by chance, so the
  # rules must not run on it (they would fail unrelated saves such as the brute-force lock).
  PASSWORD_STRENGTH_OPTIONS = { name: :username, email: :email }.freeze
  validates :password,
            password: PASSWORD_STRENGTH_OPTIONS,
            if: :plaintext_password_changing?
  # A password set through pword= is stored as its hash, so the rules above skip it: they run on the plaintext
  # pword= was given instead.
  validate :pword_plaintext_strength, if: :own_password_hash_changing?
  # Only a bcrypt hash is ever stored. A stored value that predates this check does not block saving other fields.
  validate :password_stored_as_hash, if: -> { password_changed? && password.present? }

  validates :gender,
            presence: true,
            inclusion: { in: GENDERS }

  # A stored value outside the list (older data) stays valid until it is changed,
  # so saving another field does not fail; a new value must be in the list.
  validates :faculty,
            presence: true,
            if: :student?
  validates :faculty,
            inclusion: { in: FACULTIES },
            if: -> { student? && faculty_changed? }

  validates :role,
            inclusion: { in: ROLES },
            allow_blank: true

  validates :program, 
            presence: true, 
            if: :student?

  validates :year_of_study, 
            presence: true, 
            if: :student?

  validates :identity,
            presence: true,
            inclusion: { in: IDENTITIES }

  # Anchored so only digits pass. Checked when the id changes, so a stored id of
  # another length (older data) does not block saving other fields.
  validates :student_id,
            presence: true,
            if: :student_id_required?
  validates :student_id,
            format: {
              with: /\A[0-9]{7,12}\z/,
              message: :wrong_digit_count
            },
            allow_blank: true,
            if: -> { student? && student_id_changed? }
  validates :url,
            format: {
              with: %r{\Ahttps?://[^\s<>"'{}|\\^`]+\z}i,
              message: :not_a_web_address
            },
            allow_blank: true

  # ============================================
  # Normalizations & Callbacks
  # ============================================

  normalizes :email, with: ->(email) { email.strip.downcase }
  # A blank form field means no id, so an older student row without one is not seen as changed.
  normalizes :student_id, with: ->(student_id) { student_id.strip.presence }
  # A name is words with single spaces between them.
  normalizes :name, with: ->(name) { name.squish }

  before_validation :translate_faculty

  # ============================================
  # Scopes
  # ============================================

  default_scope { where(deleted: false) }

  # True while one of this user's booking access requests is waiting for an answer.
  def booking_access_pending?
    pending_booking_request.present?
  end

  # The newest request still waiting for an answer, if any.
  def pending_booking_request
    latest_booking_request(user_booking_approvals.pending)
  end

  # The request that tells the user where their booking access stands: the pending one, else the
  # newest. Nil when there is none, or when the newest was approved but the access has since been
  # cleared, so nothing claims an access the user no longer holds.
  def booking_access_request
    request = pending_booking_request || latest_booking_request
    request if describes_booking_access?(request)
  end

  # The approval behind the access the user holds now, if it is the request that describes it.
  def approved_booking_request
    request = booking_access_request
    request if request&.approved?
  end

  # Someone else must grant booking access: a user may not grant it to their own account, an admin included.
  def booking_access_grantable_by?(approver)
    approver.id.present? && approver.id != id
  end

  # Grants booking access under the user row lock, so two approvals at once grant once. Approves the
  # request `request_id`, or else the newest pending one, or else a new request. Returns the id of
  # the granted request, or nil when the user already holds access on record (nothing changes).
  # The caller sends the mail after this returns, i.e. after the transaction has committed.
  def approve_booking_access(by:, request_id: nil)
    with_lock(GUARD_LOCK_MODE) do
      request = approvable_booking_request(request_id)
      next if booking_access_on_record?(request)

      request.approve!(by: by)
      update!(booking_approval: true)
      record_change!(:booking_access_approved, by, request_id: request.id)
      request.id
    end
  end

  # Answers no to `approval` under the user row lock (UserBookingApproval#deny!): a pending
  # request is declined and access the user holds is left alone; an approved one is revoked,
  # along with every other approved request of the user (access is one flag per user), so none
  # still lists the user as approved. Returns the approval; raises when it was already answered no.
  def deny_booking_access(approval, by:, reason: nil)
    with_lock(GUARD_LOCK_MODE) do
      approval.reload.deny!(by: by, reason: reason)
      revoke_booking_access(by: by, reason: reason) if approval.revoked?
      if approval.saved_change_to_status?
        action = approval.revoked? ? :booking_access_revoked : :booking_access_declined
        record_change!(action, by, request_id: approval.id)
      end
      approval
    end
  end

  # Records a new booking access request. Old requests stay as history, so only a pending
  # request, or access the user holds now, refuses a new one; in that case the returned record is
  # unsaved and carries the reason. The user row is locked so two submits at once cannot
  # both save a pending request.
  def request_booking_access(comments:, identity:)
    with_lock(GUARD_LOCK_MODE) do
      request = user_booking_approvals.build(date: Time.current, comments: comments, identity: identity)
      if booking_approval?
        request.errors.add(:base, :already_has_access)
      elsif booking_access_pending?
        request.errors.add(:base, :already_requested)
      else
        request.save
      end
      request
    end
  end

  # The shape error (in the current locale) when `address` could not be an
  # email address, nil when it is acceptable. The provider-typo hint is not part of it.
  def self.email_shape_error(address)
    probe = new
    EmailValidator.new(attributes: [:email], typo_check: false).validate_each(probe, :email, address)
    ErrorSentences.join(probe.errors.full_messages_for(:email)).presence
  end

  REPORT_FACULTY_LABELS = { '' => 'None', 'Génie' => 'Engineering' }.freeze

  # The faculty as the report spreadsheets have always shown it: Génie counts as
  # Engineering, a blank one is None, and any other value (a missing one
  # included) is shown as stored.
  def self.faculty_label(faculty)
    REPORT_FACULTY_LABELS.fetch(faculty, faculty)
  end

  YEAR_OF_STUDY_TEXT_ORDER = ['Alumni', 'N/A'].freeze
  UNKNOWN_YEAR_OF_STUDY = 'Unknown'

  # Counts by year of study ({ year => count }, as a group count or a tally
  # gives them), each year with its own count, in year order: the numbered
  # years (as numbers) from the first up, then Alumni, then N/A, then any
  # other text, then the users with no year (nil and empty together) as
  # Unknown; a stored Unknown is counted in that row too.
  def self.years_of_study_in_order(counts)
    counts
      .each_with_object(Hash.new(0)) { |(year, count), totals| totals[year_of_study_key(year)] += count }
      .sort_by { |year, _| year_of_study_rank(year) }
  end

  def self.year_of_study_key(year)
    text = year.to_s.strip
    return UNKNOWN_YEAR_OF_STUDY if text.empty?

    text.match?(/\A\d+\z/) ? text.to_i : text
  end
  private_class_method :year_of_study_key

  def self.year_of_study_rank(year)
    case year
    when Integer then [0, year]
    when *YEAR_OF_STUDY_TEXT_ORDER then [1, YEAR_OF_STUDY_TEXT_ORDER.index(year)]
    when UNKNOWN_YEAR_OF_STUDY then [3, 0]
    else [2, year]
    end
  end
  private_class_method :year_of_study_rank

  # The identity as the report spreadsheets have always shown it
  # (community_member is "Community member"), None when missing.
  def self.identity_label(identity)
    identity.nil? ? 'None' : identity.humanize
  end

  # An identity as the report page charts name it: humanized, a missing one
  # as Unknown, like the stored unknown identity.
  def self.identity_chart_label(identity)
    (identity || 'unknown').humanize
  end

  # { identity as the report page charts name it => number of users }, the
  # users with no identity counted with the stored unknown ones.
  def self.count_by_identity_chart_label
    group(:identity).count.each_with_object(Hash.new(0)) do |(identity, count), counts|
      counts[identity_chart_label(identity)] += count
    end
  end

  # Every user row, soft-deleted ones included. For admin views and reports, which see everything;
  # the default scope keeps deleted users out of everything else.
  def self.including_deleted
    unscope(where: :deleted)
  end

  EMAIL_CHANGE_VERIFIER = -> { Rails.application.message_verifier(:email_change) }

  # purpose-scoped, expiring reset token that dies with the
  # password it was issued for (the digest changes on every reset)
  # and with the email address it was mailed to (letter case aside). The token holds a keyed digest of the two.
  generates_token_for :password_reset, expires_in: 2.hours do
    MailedLink.keyed_digest([password&.last(10), self.class.normalize_value_for(:email, email)])
  end

  # confirmation (3 days, dies once confirmed) and unlock (1 hour, dies
  # once the lock is cleared) links are purpose-scoped as well.
  generates_token_for :email_confirmation, expires_in: 3.days do
    confirmed
  end

  generates_token_for :account_unlock, expires_in: 1.hour do
    [locked, locked_until&.to_i]
  end

  # Whether a password reset or unlock link is still accepted: the lookup the links' pages use, and the one the
  # mailer uses for a mail queued with a ready token.
  def self.password_reset_link_valid?(token)
    find_by_token_for(:password_reset, token).present?
  end

  def self.unlock_link_valid?(token)
    find_by_token_for(:account_unlock, token).present?
  end

  scope :no_waiver_users, -> { where(read_and_accepted_waiver_form: false) }
  
  scope :frequency_between_dates, ->(start_date, end_date) {
    joins(lab_sessions: :space).where(
      lab_sessions: { sign_in_time: start_date..end_date },
      spaces: { name: 'Makerspace' }
    )
  }
  
  # `active` is the legacy 2021-22 dormancy snapshot, not the deactivation state (deactivated_at).
  scope :active, -> { where(active: true) }
  # Everyone who can sign in as far as deactivation goes (legacy `active` is irrelevant).
  scope :not_deactivated, -> { where(deactivated_at: nil) }

  # Users who may hold a locker: not soft-deleted, not deactivated. Unscoped from the default scope so
  # that a soft-deleted user is a row we see and refuse (deleted = false is explicit), not a missing one.
  def self.eligible_renters
    unscoped.where(deleted: false, deactivated_at: nil)
  end
  scope :unknown_identity, -> { where(identity: 'unknown') }
  
  scope :staff, -> { where(role: %w[admin staff]) }

  # Every list of people sorts this way: by name ignoring case ("alice" next to "Alice"), then by id so two
  # people with the same name always keep the same order. Not usable under SELECT DISTINCT (the sort key is
  # not a selected column): select the users with where(id: subquery) instead of joins + distinct.
  def self.by_name
    order("LOWER(users.name) ASC", id: :asc)
  end

  # Dropdown options as [name, id] pairs, sorted with by_name: every admin, and every admin or staff member.
  def self.admin_options = where(role: "admin").by_name.pluck(:name, :id)
  def self.staff_options = staff.by_name.pluck(:name, :id)

  # Everyone who may be offered a key: staff and admins (listed whether or not
  # they have filed a key request) plus anyone who has a key request, such as a
  # Teams program member. Whether the request is approved is checked on assign.
  scope :key_assignable, -> { staff.or(where(id: KeyRequest.select(:user_id))) }
  
  scope :students, -> { where(identity: STUDENT_IDENTITIES) }
  
  scope :volunteers, -> {
    joins(:programs).where(programs: { program_type: Program::VOLUNTEER })
  }

  PICKER_MIN_LENGTH = 2
  PICKER_LIMIT = 10

  # What a "choose a user" picker searches and shows of a user to this viewer: the name and username for
  # staff (admins are staff), the username alone for everyone else.
  def self.picker_fields(viewer)
    viewer.staff? ? %i[name username] : %i[username]
  end

  # The users a "choose a user" picker offers for the text typed: part of the username, or for staff
  # also part of the name (case, accents and surrounding spaces are ignored, % and _ match
  # themselves). A term shorter than PICKER_MIN_LENGTH matches nobody. At most PICKER_LIMIT users, by
  # name then id. Email is never searched.
  def self.picker_search(term, viewer)
    return none if term.to_s.strip.length < PICKER_MIN_LENGTH

    matching_picker_text(term, viewer).by_name.limit(PICKER_LIMIT)
  end

  # The users in the current scope that a "choose a user" picker would find for this viewer by the text typed.
  # A blank text keeps every user.
  def self.matching_picker_text(term, viewer)
    matching_text(term, *picker_fields(viewer).map { |field| "users.#{field}" })
  end

  # Staff-facing substring search over name, email and username (accent- and
  # case-insensitive). LIKE wildcards in the query match literally.
  scope :text_search, ->(query) { matching_text(query, :name, :email, :username) }

  # Loads each user with a last_sign_in_time attribute in the same query, without loading the lab sessions.
  scope :with_last_sign_in, -> { select("users.*", "#{LAST_SIGN_IN_SQL} AS last_sign_in_time") }

  # Admins who can still sign in. A locked admin (admin lock, or too many failed
  # attempts) cannot sign in (CredentialAuthenticator), so does not count.
  # A deactivated admin (User#deactivate!) cannot either.
  scope :usable_admins, -> { where(role: "admin").can_sign_in }

  # Accounts that can sign in: not deactivated, and not locked (an expired timed lockout no longer
  # counts). Deleted accounts are already left out by the default scope.
  scope :can_sign_in, -> {
    where(deactivated_at: nil).where("users.locked IS NOT TRUE OR users.locked_until < ?", Time.current)
  }

  # The lock of every write that takes turns on a member's row. FOR UPDATE would also wait for, and be waited for
  # by, a foreign key check of a row that only refers to the member (guarding_last_admin! says when that deadlocks).
  GUARD_LOCK_MODE = "FOR NO KEY UPDATE"

  # The order several members' rows are locked in (see guarding_last_admin!): admin rows first, then the others,
  # each by id.
  scope :in_lock_order, -> { order(Arel.sql("(users.role = 'admin') IS TRUE DESC"), :id) }

  # Runs the block (a demotion, admin lock, soft delete or deactivation of `affected_ids`) only if
  # at least one usable admin remains outside them; otherwise raises LastAdminError
  # and the block never runs. Every such change must go through here.
  #
  # ALWAYS, before anything is decided, ALL admin rows are locked (FOR NO KEY UPDATE, in
  # id order) and then the affected rows (also in id order), and the locks are held until
  # the transaction ends. Whether the change touches an admin, only_if, and the
  # usable-admin check are all evaluated from state read under those locks, and the
  # block runs on rows that cannot change role meanwhile. Deciding first and locking
  # after (e.g. "no admin is affected, so lock nothing") is a race: another
  # transaction can promote the target in between, and the block would then demote
  # an admin that nothing protected. Every role change takes the admin locks, so they
  # are serialized with each other; a promotion takes the same locks, in the same
  # order, and is never refused.
  #
  # Lock mode: FOR NO KEY UPDATE, not FOR UPDATE. It conflicts with itself, so guard
  # callers still serialize, but not with KEY SHARE, which Postgres takes on a user
  # row whenever a row referencing it is inserted (api_refresh_tokens.user_id).
  # FOR UPDATE would deadlock with ApiRefreshToken#rotate!: the guard holds the user
  # row and waits for the token rows that rotate! holds while its successor INSERT
  # waits for the user row (bump_token_version! no longer waits on token rows, but a
  # guarded block can). Any other lock on a users row inside a guarded block must use
  # the same mode.
  #
  # Global lock order, for every caller: admin rows, then the target rows, each
  # ORDER BY id (the in_lock_order scope). change_roles! follows it, so two of them
  # cannot deadlock.
  #
  # Known, intentional gap: the automatic failed-login lockout (record_failed_attempt!)
  # does NOT go through here. It is a timed 5-minute lock bounded by the login rate
  # limit, an existing lockout-DoS trade-off logged for later.
  #
  # only_if: optional lambda run AFTER the locks are taken (so on fresh state); when
  # it returns false the last-admin check is skipped (the change is not a removal,
  # e.g. an unlock or a promotion). It may re-read the (already locked) target row.
  def self.guarding_last_admin!(affected_ids, message: LAST_ADMIN_MESSAGE, only_if: nil)
    affected_ids = Array(affected_ids)
    transaction do
      where(role: "admin").order(:id).lock(GUARD_LOCK_MODE).pluck(:id)
      where(id: affected_ids).order(:id).lock(GUARD_LOCK_MODE).pluck(:id)
      enforce = only_if.nil? || only_if.call
      if enforce && where(role: "admin", id: affected_ids).exists? &&
         usable_admins.where.not(id: affected_ids).none?
        raise LastAdminError, message
      end

      yield
    end
  end

  # Deleting and restoring accounts run one at a time: a transaction-scoped advisory lock is taken
  # before any row lock. The caller then re-reads the user under a row lock, so a second request
  # for the same account finds the work already done.
  def self.serialising_account_deletion
    transaction do
      connection.execute("SELECT pg_advisory_xact_lock(hashtextextended('account_deletion', 0))")
      yield
    end
  end

  # Deleting an account hides it; nothing the user did is deleted. Each repository they own passes to
  # another member, or is hidden when there is none, and a lab session still open is ended now, so a
  # deleted user is not listed as in a space. The user's uOEng record is removed: it is a copy of
  # uOttawa data that a later check fetches again. Every other row (visits, certifications,
  # training) stays as it was. Raises LastAdminError for the last usable admin. Returns false, doing nothing,
  # if the account was already deleted by another request. With an actor, the actor's role is read
  # again once the admin rows are locked, and NotAdminError is raised if they are no longer an admin.
  def self.delete_account!(user, by:)
    serialising_account_deletion do
      guarding_last_admin!([user.id]) do
        raise NotAdminError unless by && where(id: by.id, role: "admin").exists?

        next false if user.lock!(GUARD_LOCK_MODE).deleted?

        Repository.release_owned_by!(user)
        LabSession.where(user_id: user.id).active.update_all(sign_out_time: Time.zone.now)
        UoengProfile.where(user_id: user.id).delete_all
        user.soft_delete!
        user.record_change!(:account_deleted, by)
        true
      end
    end
  end

  # Brings back what delete_account! hid: the account and the repositories it hid. Repositories
  # handed to another member stay with them. Returns false, doing nothing, if the account is not
  # deleted (already restored by another request).
  def self.restore_account!(user, by: nil)
    serialising_account_deletion do
      next false unless user.lock!(GUARD_LOCK_MODE).deleted?

      Repository.restore_hidden_for!(user)
      user.restore!
      user.record_change!(:account_restored, by)
      true
    end
  end

  # Sets the spaces of several staff members in ONE transaction: every one of them changes or none does.
  # `space_ids_by_user_id` maps a user id to the space ids chosen for them; users who are not staff are skipped.
  # Raises SpacesNotAssignedError, naming the user, when a chosen space does not exist. `by` is the admin, recorded
  # in the change history. The rows are locked first, in the order every change of several members uses
  # (in_lock_order), so two admins saving the same staff members wait instead of deadlocking, and each role is read
  # under its lock.
  def self.assign_spaces_to!(space_ids_by_user_id, by: nil)
    chosen = space_ids_by_user_id.transform_keys(&:to_i)
    transaction do
      where(id: chosen.keys).in_lock_order.lock(GUARD_LOCK_MODE).each do |user|
        user.assign_spaces!(clean_space_ids(chosen.fetch(user.id)), by: by) if user.staff?
      end
    end
  end

  # Role change for several users in ONE transaction (all-or-nothing; the cable
  # disconnects fire after commit). Refuses, with LastAdminError, a change that
  # would leave no usable admin (see guarding_last_admin!). Promoting never removes
  # an admin, so it is not checked, but it takes the same locks in the same order.
  def self.change_roles!(user_ids, new_role, by: nil)
    user_ids = Array(user_ids).map(&:to_i).reject(&:zero?)
    guarding_last_admin!(user_ids, only_if: -> { new_role != "admin" }) do
      # rows already locked (in id order) by the guard
      where(id: user_ids).order(:id).each do |user|
        Rails.logger.info "[ROLE_CHANGE] User##{user.id} role changed from '#{user.role}' to '#{new_role}' by Admin##{by&.id}"
        user.change_role!(new_role, by: by)
      end
    end
  end

  # The role change (when new_role is given) and the spaces assignment (when a hash is given) of one admin request,
  # in ONE transaction: a refused space leaves every role as it was. The cable disconnects of a demotion wait for
  # the outer commit (ActiveRecord.after_all_transactions_commit), so a rolled-back request closes no connection.
  def self.change_roles_and_spaces!(user_ids, new_role, space_ids_by_user_id, by: nil)
    transaction do
      change_roles!(user_ids, new_role, by: by) if new_role
      assign_spaces_to!(space_ids_by_user_id, by: by) if space_ids_by_user_id
    end
  end

  # Space ids as the forms send them, as integers: a blank value (an empty select option) is no space.
  def self.clean_space_ids(space_ids)
    Array(space_ids).map(&:to_i).reject(&:zero?)
  end
  private_class_method :clean_space_ids

  # Promotes the users with these usernames to staff (an admin or staff member keeps their role) and adds the spaces
  # to each, in ONE transaction: a space that does not exist (SpacesNotAssignedError) leaves everyone as they were.
  # Names that match no user are skipped. Their existing spaces are kept.
  def self.promote_and_add_spaces!(usernames, space_ids, by: nil)
    users = where(username: Array(usernames)).order(:id).to_a
    space_ids = clean_space_ids(space_ids)
    transaction do
      promote_to_staff!(users.map(&:id), by: by)
      users.each { |user| user.add_spaces!(space_ids, by: by) }
    end
  end

  # Promotes users below staff to staff, re-reading each role once the rows are locked, so a user
  # made staff or admin in the meantime is left as they are. Takes the locks of change_roles! and
  # never removes an admin, so it needs no last-admin check.
  def self.promote_to_staff!(user_ids, by: nil)
    user_ids = Array(user_ids)
    guarding_last_admin!(user_ids, only_if: -> { false }) do
      where(id: user_ids).merge(where(role: nil).or(where.not(role: %w[staff admin]))).order(:id).each do |user|
        Rails.logger.info "[ROLE_CHANGE] User##{user.id} role changed from '#{user.role}' to 'staff' by Admin##{by&.id}"
        user.change_role!("staff", by: by)
      end
    end
  end

  # ============================================
  # Class Methods
  # ============================================

  # Case-insensitive; a missing name finds nobody.
  def self.find_by_username(username)
    find_by('lower(username) = ?', username.to_s.downcase)
  end

  def self.username_or_email(username_email)
    normalized = username_email.to_s.downcase.strip
    where('lower(username) = ?', normalized)
      .or(where('lower(email) = ?', normalized))
      .first
  end

  def self.authenticate(username_email, password)
    user = username_or_email(username_email)
    return nil unless user
    
    if user.authenticate_password(password)
      user.reset_auth_attempts!
      user
    else
      user.record_failed_attempt!
      nil
    end
  end

  # ============================================
  # Instance Methods - Authentication
  # ============================================

  def authenticate_password(plain_password)
    pword == plain_password
  end

  def pword
    @pword ||= Password.new(password)
  end

  # Whether the stored hash was made at a lower bcrypt cost than the one new passwords get.
  def password_hash_outdated?
    pword.cost < BCrypt::Engine.cost
  end

  # After the correct plaintext was checked: stores it again at the current bcrypt cost when the stored hash
  # is at a lower one (the old hash is replaced). Writes the password column only: no validations, no token
  # version change, so sessions stay valid. The write only happens while the stored hash is still the one that
  # was checked, so a password changed meanwhile is never overwritten. Returns whether a new hash was stored.
  # A pending password-reset link stops working afterwards: that token is derived from the stored hash
  # (generates_token_for :password_reset).
  def rehash_password!(plain_password)
    return false unless password_hash_outdated?

    hashed = Password.create(plain_password)
    return false unless self.class.where(id: id, password: password).update_all(password: hashed.to_s) == 1

    self.password = hashed.to_s
    clear_attribute_changes([:password])
    @pword = hashed
    true
  end

  # The memoized Password must not outlive the row it was built from
  # (a rolled-back change_password reloads the user).
  def reload(*)
    @pword = nil
    @own_password_hash = nil
    @pword_plaintext = nil
    super
  end

  # True unless the value in `password` is the hash pword= produced: a
  # bcrypt-SHAPED string typed by a user is still a plaintext password.
  def plaintext_password_changing?
    password_changed? && password.present? && password != @own_password_hash
  end

  def own_password_hash_changing?
    @pword_plaintext.present? && password_changed? && password == @own_password_hash
  end

  # The password validator reads the attribute from the record it is given, so it is run on a stand-in that holds
  # the plaintext and this user's name, username and email.
  PasswordCandidate = Struct.new(:password, :name, :username, :email) do
    def errors = @errors ||= ActiveModel::Errors.new(self)
  end

  def pword_plaintext_strength
    candidate = PasswordCandidate.new(@pword_plaintext, name, username, email)
    ActiveModel::Validations::PasswordValidator
      .new(attributes: [:password], **PASSWORD_STRENGTH_OPTIONS)
      .validate_each(candidate, :password, @pword_plaintext)
    candidate.errors[:password].each { |message| errors.add(:password, message) }
  end

  def password_stored_as_hash
    errors.add(:password, "is not stored as a hash") unless BCrypt::Password.valid_hash?(password)
  end

  # Problems with a candidate plaintext password (strength rules only; no other
  # validation of the user runs). Leaves the plaintext assigned, like update would.
  def plaintext_password_problems(plain)
    errors.clear
    self.password = plain
    self.password_confirmation = plain
    errors.add(:password, :blank) if plain.blank?
    if plain.present?
      ActiveModel::Validations::PasswordValidator
        .new(attributes: [:password], **PASSWORD_STRENGTH_OPTIONS)
        .validate_each(self, :password, plain)
    end
    errors.full_messages_for(:password)
  end

  # Stores a new password and what goes with it (token_version bump, and the
  # timed lockout if asked) with ONE UPDATE of those columns only. The plaintext
  # was checked beforehand (plaintext_password_problems); validating the whole row
  # again would block users whose row fails an unrelated, legacy validation
  # (old usernames, a stale gender, a student without a program ...).
  # Callers must have checked plaintext_password_problems(plain) first (one UPDATE, no transaction needed).
  #
  # Compare-and-set from the token_version this instance was LOADED with (the version
  # the session or token authenticated with): if a revocation committed meanwhile, or
  # the account was soft-deleted or removed, nothing is written and
  # ActiveRecord::StaleObjectError is raised, and the instance is left as it was
  # loaded (nothing assigned, not dirty). The caller's credential is dead; it is
  # never re-synced to the new version. Only after the UPDATE succeeded does the
  # instance take the new password and version.
  def store_new_password!(plain, clear_timed_lock: false)
    loaded_version = token_version_in_database
    hashed = Password.create(plain)
    columns = [:password]
    assign_attributes(password: hashed.to_s)
    if clear_timed_lock && timed_lockout?
      assign_attributes(locked: false, auth_attempts: 0, locked_until: nil)
      columns += %i[locked auth_attempts locked_until]
    end
    stored = false
    begin
      stored = bump_token_version!(*columns, from_version: loaded_version)
    ensure
      # Any failure (no row matched, or the UPDATE itself raised) leaves the instance as loaded.
      restore_attributes(columns) unless stored
    end
    raise ActiveRecord::StaleObjectError.new(self, "store a new password for") unless stored

    @pword = hashed
    @own_password_hash = hashed.to_s
    self.password_confirmation = hashed
    self
  end

  # The one way to end every credential of a user (password change/reset, admin
  # lock, soft delete): increments token_version IN SQL (never from a possibly
  # stale in-memory value, so concurrent bumps cannot overwrite each other) in the
  # same UPDATE that writes the given columns' current in-memory values (and
  # updated_at), no validations or callbacks. That ONE UPDATE is the revocation: the
  # access JWTs, legacy JWTs, cookie sessions, websocket handshakes and /api/v1
  # refresh tokens (ApiRefreshToken#usable?) are all checked against token_version.
  # After the real commit (also inside a caller's transaction) the websockets are
  # closed first (the access cut that matters), then the refresh-token rows are
  # marked revoked (bookkeeping, best effort: a failure is reported, never raised,
  # and cannot undo the bump).
  #
  # from_version: makes the bump conditional and idempotent (compare-and-set): the
  # UPDATE only matches while token_version still equals it, and when it matches no
  # row nothing else runs and false is returned. Any number of callers holding the
  # same version race safely; exactly one bumps.
  # With from_version the UPDATE also requires deleted = false (the column list may
  # set it: the condition is on the row as it was): a soft-deleted or missing row
  # returns false. Without it (admin lock, soft delete, deactivation: the admin's
  # decision stands whatever state the row is in) any existing row is bumped,
  # soft-deleted or not, and only a missing row raises ActiveRecord::RecordNotFound
  # (never a silent no-op).
  def bump_token_version!(*columns, from_version: nil)
    values = columns.index_with { |column| self[column] }
    written = write_and_bump_token_version(values, from_version: from_version)
    unless written
      return false if from_version

      raise_missing_row!
    end

    apply_bumped_row(written, values)
  end

  # The key of the re-authentication attempt counter: per user AND token_version, so
  # signing in again (or any bump) starts a fresh budget.
  def reauth_attempts_key
    "reauth/#{id}/#{token_version_in_database}"
  end

  # Counts one failed/attempted re-authentication and, when that is over `max`, ends
  # every credential of the user, in ONE transaction: the counter upsert, then (over
  # the limit) the compare-and-set bump from the version the key was built from. Of
  # any number of racing over-limit callers exactly one bumps. Returns the count; the
  # bump is a no-op when another caller bumped first or the row is gone or
  # soft-deleted (the credential is dead either way). Anything that raises
  # rolls the count back and propagates (fail closed).
  #
  # Lock order: the counter row (the upsert), then the user row (the bump). No path
  # takes a users lock and then a rate_limit_counters row, and no token-row lock is
  # taken inside. Keep it that way. Its own top-level transaction (own_transaction:
  # it refuses to run inside a caller's), so every lock wait is bounded by LOCK_TIMEOUT.
  def count_reauth_attempt!(max:, window:)
    RateLimitCounter.own_transaction("User#count_reauth_attempt!") do
      count = RateLimitCounter.increment(reauth_attempts_key, 1, expires_in: window)
      bump_token_version!(from_version: token_version_in_database) if count > max
      count
    end
  end

  def email_held_by_any_account?
    User.unscoped.holding_email(email).exists?
  end

  # Sets a password typed in a form, where password_confirmation holds what was typed again. Only the hash is
  # kept; a confirmation that does not match stays as typed so the confirmation check reports it. A blank password
  # is left unset, so it is reported as missing.
  def choose_password(plain)
    return if plain.blank?

    typed_again = password_confirmation
    self.pword = plain
    self.password_confirmation = typed_again unless typed_again.nil? || typed_again == plain
  end

  def pword=(new_password)
    @pword_plaintext = new_password.to_s
    @pword = Password.create(new_password)
    @own_password_hash = @pword.to_s
    self.token_version += 1 if persisted?
    self.password = @pword
    self.password_confirmation = @pword
  end

  # Secrets never leave the server: every JSON rendering of a user
  # (as_json/to_json/render json:) goes through serializable_hash.
  # The year-of-study reference point is not sent either: year_of_study is sent
  # as the current year instead. wallet is sent as the CC balance (the cc_moneys sum,
  # get_total_cc), not the users.wallet column, which is no longer written. A caller
  # serializing many users passes cc_balance: (from User.cc_balances) to spare a SUM per user.
  SERIALIZATION_EXCLUDED_ATTRIBUTES = %w[password access_token year_of_study_entered year_of_study_set_on
                                         year_of_study_set_by].freeze

  # What the staff app reads of a user: at login and at the signed-in check, and on a profile page.
  STAFF_APP_SESSION_FIELDS = %i[id username role].freeze
  STAFF_APP_PROFILE_FIELDS = %i[id username name email faculty program year_of_study identity role].freeze

  def serializable_hash(options = nil)
    options = options ? options.dup : {}
    cc_balance = options.delete(:cc_balance)
    # Rails ignores :except when :only is given, so filter both.
    options[:only] = Array(options[:only]).map(&:to_s) - SERIALIZATION_EXCLUDED_ATTRIBUTES if options[:only]
    options[:except] = Array(options[:except]).map(&:to_s) | SERIALIZATION_EXCLUDED_ATTRIBUTES
    serialize_computed_values(super, cc_balance)
  end

  def staff_app_session_json
    serializable_hash(only: STAFF_APP_SESSION_FIELDS)
  end

  # The profile fields, and the card number of the linked card when there is one.
  def staff_app_profile_json
    json = serializable_hash(only: STAFF_APP_PROFILE_FIELDS)
    json["rfid"] = rfid.serializable_hash(only: [:card_number]) if rfid
    json
  end

  # Lock bookkeeping uses update_columns: a validated update silently fails for a
  # row that is invalid for an unrelated legacy reason, and the lock would never
  # persist (unlimited guessing).
  def reset_auth_attempts!
    update_columns(auth_attempts: 0)
  end

  def record_failed_attempt!
    increment!(:auth_attempts)
    lock_account! if auth_attempts >= MAX_AUTH_ATTEMPTS
  end

  # A lock (timed or admin) blocks NEW logins; it never ends existing sessions.
  def lock_in_effect?
    locked? && (locked_until.nil? || locked_until > Time.current)
  end

  # The brute-force lockout (locked_until within TIMED_LOCKOUT_CEILING, or already
  # lapsed), as opposed to an admin lock (99 years ahead, or no end). The ceiling is
  # deliberately far above LOCK_DURATION so clock skew between nodes cannot
  # misclassify a lock. Only the timed kind is cleared by a password reset. The
  # migration backfill (AddTokenVersionToUsers) uses the same one-day threshold.
  TIMED_LOCKOUT_CEILING = 1.day

  def timed_lockout?
    locked? && locked_until.present? && locked_until <= TIMED_LOCKOUT_CEILING.from_now
  end

  # Never shortens an existing lock (an admin lock lasts 99 years): a no-op, and
  # no second unlock mail, when the user is already locked for longer.
  def lock_account!
    new_until = LOCK_DURATION.from_now
    return if lock_in_effect? && (locked_until.nil? || locked_until >= new_until)

    update_columns(locked: true, locked_until: new_until)
    send_unlock_email
  end

  def send_unlock_email
    MsrMailer.unlock_account(self, MailedLink.request(self, :account_unlock)).deliver_later
  end

  def token(exp = 14.days.from_now.to_i)
    JWT.encode(
      { user_id: id, ver: token_version, exp: exp },
      Rails.application.credentials.secret_key_base,
      'HS256'
    )
  end

  # bound to this user, the target address, the current address
  # (so it is single-use: it dies once the address changes) and the
  # token_version (so a password change/reset or an admin lock ends a pending
  # change too); purpose-scoped, valid for EMAIL_CHANGE_LIFETIME.
  def generate_email_change_token(new_email)
    sign_link(:email_change, link_payload(:email_change, new_email:), expires_at: MailedLinks::EMAIL_CHANGE_LIFETIME.from_now)
  end

  # Returns [user, new_email] for a live token, nil otherwise.
  def self.email_change_from_token(token)
    id, new_email, old_email, version = email_change_claim(token)
    user = find_by(id: id) if id
    [user, new_email] if user && user.email == old_email && user.token_version == version
  end

  # What a signed, unexpired email-change token says: [user id, new address, old address, token_version].
  def self.email_change_claim(token)
    EMAIL_CHANGE_VERIFIER.call.verified(token.to_s, purpose: :email_change)
  end

  # Applies the change of address a token stands for to this account. The row is locked and read again, and the
  # token is checked against it, so two confirmations at the same moment change the address once. Says what
  # happened: :changed (the caller mails the old address), :already_changed, :refused (the errors say why, when a
  # validation did) or :stale when the token is not for this account as it is now.
  def apply_email_change(token)
    claimed_id, new_email, old_email, version = self.class.email_change_claim(token)
    with_lock(GUARD_LOCK_MODE) { apply_claimed_email_change([claimed_id, version], old_email, new_email) }
  rescue ActiveRecord::RecordNotUnique
    :refused
  end

  # The part of apply_email_change that runs on the locked row; `account` is the id and token_version claimed.
  def apply_claimed_email_change(account, old_email, new_email)
    return :stale unless account == [id, token_version] && [old_email, new_email].include?(email)
    return :already_changed if email == new_email

    update(email: new_email) ? :changed : :refused
  end
  private :apply_claimed_email_change

  # True when the only thing stopping a new sign-up is that its email already belongs to an
  # account: a live one (the uniqueness error) or a deleted one, which the default scope hides
  # from validation but whose row still holds the address.
  def only_email_taken?
    return email_held_by_any_account? if valid?
    return false unless errors.of_kind?(:email, :taken)

    errors.delete(:email, :taken)
    errors.empty?
  end

  # Saves a new account. Returns nil, saving nothing, when another sign-up took the address
  # between validation and the insert.
  def save_unless_email_taken
    save
  rescue ActiveRecord::RecordNotUnique
    raise unless email_held_by_any_account?

    nil
  end

  def send_password_reset
    MsrMailer.forgot_password(email, MailedLink.request(self, :password_reset)).deliver_later
  end

  # ============================================
  # Instance Methods - Role Checks
  # ============================================

  def student?
    STUDENT_IDENTITIES.include?(identity)
  end

  # A student must give a student id when the account is created and when the identity
  # or the id changes; an older student row without one stays saveable for other fields.
  def student_id_required?
    student? && (new_record? || identity_changed? || student_id_changed?)
  end

  # The role being previewed (RolePreview), for this object only: it is never assigned to `role`, so no
  # save can store it. Nil when the user previews nothing.
  attr_reader :previewed_role

  # Makes the role predicates answer for `previewed_role` when the user may preview it; anything else is
  # ignored. Kept across reload (it is not an attribute).
  def preview_as(previewed_role)
    @previewed_role = previewed_role if previewable_role?(previewed_role)
    self
  end

  # Only an admin, by the stored role, may preview the site as another role.
  def can_preview_roles?
    role == "admin"
  end

  def previewable_role?(previewed_role)
    can_preview_roles? && PREVIEWABLE_ROLES.include?(previewed_role)
  end

  # The user menu offers the previews to an admin who is not previewing already.
  def can_start_previewing?
    can_preview_roles? && !previewing_role?
  end

  def previewing_role?
    previewed_role.present?
  end

  # The role the predicates answer for: the previewed one, else the stored one.
  def effective_role
    previewed_role || role
  end

  def admin?
    effective_role == "admin"
  end

  # Who may see the private sections of this user's profile. Each section
  # keeps the audience its tab has always had.
  def keys_visible_to?(viewer)
    viewer.staff?
  end

  def lockers_visible_to?(viewer)
    viewer == self || viewer.staff?
  end

  def certifications_visible_to?(viewer)
    viewer == self || viewer.staff?
  end

  # The CC Money balance is private to its owner and staff; reputation is public.
  def cc_balance_visible_to?(viewer)
    viewer == self || viewer.staff?
  end

  def roles_visible_to?(viewer)
    viewer.admin?
  end

  def key_certification_visible_to?(viewer)
    viewer.admin? || (viewer == self && can_request_keys?)
  end

  # The profile JSON (the user with their card, programs and certifications) is for the user,
  # staff and admins.
  def profile_json_visible_to?(viewer)
    viewer.staff? || viewer == self
  end

  # Staff and Teams members keep an empty key certification, made the first time they open their
  # own profile.
  def ensure_key_certification
    return unless key_certification.nil? && can_request_keys?

    build_key_certification.save
  end

  # Admin lock: blocks new logins for 99 years AND ends every existing session and JWT
  # for good by bumping token_version. The bump is a SQL increment (not
  # token_version + 1 computed from a possibly stale in-memory value), so a password
  # reset racing with the lock cannot overwrite it with an equal or lower version.
  # Column writes only (no validations): a row that is invalid for an unrelated
  # legacy reason must still be lockable.
  # A lock is recorded in the change history with `by`, the admin, unless the stored row was already admin-locked;
  # a repeated lock still bumps token_version.
  def admin_lock!(by: nil)
    transaction do
      already_locked = admin_locked_in_database?
      assign_attributes(locked: true, locked_until: 99.years.from_now, auth_attempts: MAX_AUTH_ATTEMPTS)
      bump_token_version!(:locked, :locked_until, :auth_attempts).tap do
        record_change!(:account_locked, by) unless already_locked
      end
    end
  end

  # Does not restore token_version: sessions and JWTs revoked by the lock stay dead. Recorded in the change history
  # with `by` when the stored row was locked (by an admin or by failed sign-ins).
  def admin_unlock!(by: nil)
    transaction do
      was_locked = stored_lock&.first
      update_columns(locked: false, locked_until: nil, auth_attempts: 0, updated_at: Time.current)
      record_change!(:account_unlocked, by) if was_locked
    end
    self
  end

  # Closes this user's open websocket connections (ApplicationCable identifies them
  # by current_user). Called when the credentials or rights behind them change:
  # sign out, password change/reset, admin lock, demotion from staff/admin. A
  # still-valid session simply reconnects and is re-checked at the handshake.
  # Best effort: it runs after the change is already committed (mostly from the
  # change_role!, the merge task and bump_token_version!; the solid_cable broadcast is an INSERT that can fail),
  # so a failure is reported, never raised.
  # Rescues StandardError, not just ActiveRecordError: any broadcast failure (Timeout,
  # a raw PG error from the pool, ActionCable server errors) must not 500 a role change,
  # delete, lock or logout that already happened. Rails.error.report keeps real bugs
  # visible in the error tracker.
  def disconnect_cable!
    ActionCable.server.remote_connections.where(current_user: self).disconnect
  rescue StandardError => e
    Rails.error.report(e, handled: true)
  end

  # Marks the email confirmed. Skips validations, like change_role!, so a row that no longer passes
  # them (older data) is still confirmed. Locks and re-reads the row, so of two confirmations at the same
  # moment only one returns the user (the caller mails it); the other returns nil.
  def confirm_email!
    with_lock(GUARD_LOCK_MODE) do
      unless confirmed?
        self.confirmed = true
        save!(validate: false)
        self
      end
    end
  end

  # Role writes skip validations only (a row that is invalid for an unrelated legacy reason must still be
  # demotable). A demotion from staff or admin closes the user's open websocket connections once the real commit
  # has happened, also when this runs inside an outer transaction (StaffDashboardChannel authorizes at subscribe
  # time only, so an open connection would otherwise keep receiving broadcasts). A role that changes is recorded
  # in the change history with `by`, the admin; setting the role a user already has records nothing.
  def change_role!(new_role, by: nil)
    raise ArgumentError, "unknown role #{new_role.inspect}" unless ROLES.include?(new_role)

    was_staff = staff?
    transaction do
      old_role = role
      self.role = new_role
      save!(validate: false)
      record_change!(:role_changed, by, from: old_role, to: new_role) unless old_role == new_role
    end
    ActiveRecord.after_all_transactions_commit { disconnect_cable! } if was_staff && !staff?
    self
  end

  # Also revokes every session and JWT issued so far (SQL increment, like admin_lock!,
  # so a concurrent bump is not overwritten): restore! must not revive them.
  def soft_delete!
    self.deleted = true
    bump_token_version!(:deleted)
  end

  def restore!
    self.deleted = false
    save!(validate: false)
    self
  end

  # Deactivation and reactivation both end every credential issued so far (cookie
  # sessions, access and legacy JWTs, websockets, /api/v1 refresh tokens): `deactivated_at`
  # is set (or cleared) and token_version bumped in ONE UPDATE, so reactivating an account
  # never revives what was issued before. These are the only ways to change
  # `deactivated_at` (it is attr_readonly). Each returns whether it changed anything: the
  # UPDATE only matches a row whose state differs, so a repeated call bumps and revokes
  # nothing.
  # deactivate! runs inside guarding_last_admin!, so deactivating the last usable
  # admin raises LastAdminError and changes nothing (an already deactivated account is a
  # no-op, not a removal). A change is recorded in the change history with `by`, the admin; a no-op is not.
  def deactivate!(by: nil)
    # Only a target that currently counts as a usable admin can be a removal (usable_admins
    # requires deactivated_at IS NULL, so an already deactivated target is a no-op, and a
    # locked admin is not refused). One read, under the guard's locks. The no-op decision itself is the
    # UPDATE's state condition in change_deactivation!.
    self.class.guarding_last_admin!([id], only_if: -> { self.class.unscoped.merge(self.class.usable_admins).where(id: id).exists? }) do
      change_deactivation!(true).tap { |changed| record_change!(:account_deactivated, by) if changed }
    end
  end

  def reactivate!(by: nil)
    transaction do
      change_deactivation!(false).tap { |changed| record_change!(:account_reactivated, by) if changed }
    end
  end

  # Records one change to this account in its change history (AdminChange), in the caller's transaction. `by` is
  # who made it (nil: the system or the console); `details` are ids and changed values only. Every writer of the
  # history goes through here.
  def record_change!(action, by, **details)
    admin_changes.create!(action: action.to_s, actor: by, details: details, occurred_at: Time.current)
  end

  # Only an admin may deactivate an account, and never their own.
  def deactivatable_by?(actor)
    actor.admin? && actor.id != id
  end

  def deactivated?
    deactivated_at.present?
  end

  # Where the user's room booking access stands: :granted (they may book), :pending (a request waits for an
  # answer) or :none.
  def booking_access_state
    return :granted if booking_approval?

    booking_access_pending? ? :pending : :none
  end

  # The user's highest certification in each training (Certification.highest_certifications), by training name.
  def highest_certifications_by_training
    Certification.highest_certifications(id).sort_by { |certification| certification.training.localized_name }
  end

  # Certifications taken away from the user (demoted or revoked), which the default scope hides.
  def demoted_certifications
    Certification.inactive.where(user_id: id)
  end

  # Why the right password would not sign this account in now, or nil when it would: deleted, a lock still in
  # effect (a lapsed timed lockout no longer counts), deactivated (:inactive, the name the API error code
  # account_inactive keeps), then an unconfirmed email. CredentialAuthenticator answers a correct password from
  # this; the admin user inspection shows it.
  def sign_in_refusal
    return :deleted if deleted?
    return :locked if lock_in_effect?
    return :inactive if deactivated?

    :unconfirmed unless confirmed?
  end

  def staff?
    effective_role.in?(%w[staff admin])
  end

  def regular_user?
    effective_role == "regular_user"
  end

  def volunteer?
    programs.exists?(program_type: Program::VOLUNTEER)
  end

  def dev_program?
    programs.exists?(program_type: Program::DEV_PROGRAM)
  end

  def teams_program?
    programs.exists?(program_type: Program::TEAMS)
  end

  # Staff, admins and Teams program members may request keys and keep a key certification.
  def can_request_keys?
    staff? || teams_program?
  end

  # Sets the development / volunteer / teams memberships. Each argument is true
  # (join), false (leave) or nil (leave as is; only meaningful for teams).
  # All-or-nothing: raises ActiveRecord::RecordInvalid / RecordNotDestroyed (and
  # rolls everything back) when a step fails. Returns the user's program types afterwards.
  def sync_programs!(development:, volunteer:, teams: nil)
    transaction do
      { Program::DEV_PROGRAM => development, Program::VOLUNTEER => volunteer, Program::TEAMS => teams }.each do |type, wanted|
        next if wanted.nil?

        if wanted
          Program.join(self, type)
        else
          programs.find_by(program_type: type)&.destroy!
        end
      end
    end
    programs.reload.pluck(:program_type)
  end

  # The spaces this user may switch the staff dashboard to: every space for staff and admins, whatever spaces they
  # are assigned to (assignments set calendar colours and shift lists, not where staff may work).
  def workable_spaces
    staff? ? Space.all : Space.where(id: staff_spaces.select(:space_id))
  end

  # The spaces the user is staffed in: the ones the admin and staff calendars offer.
  def calendar_spaces
    Space.where(id: staff_spaces.select(:space_id))
  end

  # The space the calendars show: the saved space when the user is staffed in it, else the first space they are
  # staffed in (the lowest id), else nil.
  def calendar_space
    calendar_spaces.find_by(id: space_id) || calendar_spaces.order(:id).first
  end

  # Whether this user may work in the space (switch to it, sign people in and out, open training sessions there):
  # staff and admins in any space. The staff dashboard, /api/v1, the kiosk and the shifts feed all ask this.
  def can_work_in?(space)
    workable_spaces.exists?(space.id)
  end

  # The space the staff app opens in: the saved space when they may work in it, else the first space they may work
  # in (the lowest id), else nil.
  def current_space
    workable_spaces.find_by(id: space_id) || workable_spaces.order(:id).first
  end

  # Makes space_ids the spaces this staff member is assigned to: adds the missing ones and removes the others. Their
  # saved space is kept: staff and admins work in any space. The spaces added and removed are recorded in the change
  # history with `by`, the admin (nothing when none changed); so are those of add_spaces!.
  def assign_spaces!(space_ids, by: nil)
    recording_space_changes(by, space_ids) do
      add_listed_spaces!(space_ids)
      staff_spaces.where.not(space_id: space_ids).destroy_all
    end
  end

  # Adds the spaces this staff member is not yet assigned to and keeps the others. Raises SpacesNotAssignedError,
  # adding nothing, when a chosen space does not exist.
  def add_spaces!(space_ids, by: nil)
    recording_space_changes(by, space_ids) { add_listed_spaces!(space_ids) }
  end

  def internal?
    INTERNAL_IDENTITIES.include?(identity)
  end

  # ============================================
  # Instance Methods - Avatar
  # ============================================

  # The avatar at the given size (:icon or :portrait), or the default picture.
  def display_avatar(size = :portrait)
    avatar.attached? ? ImageVariants.at_size(avatar, size) : '/default-avatar.png'
  end

  def has_avatar?
    avatar.attached?
  end

  # ============================================
  # Instance Methods - Location & Sessions
  # ============================================

  def location
    latest_lab_session&.space&.name || 'no sign in yet'
  end

  # The user's newest session (highest id) in any space. Reads the loaded sessions, so a
  # listing of many users preloads them once; otherwise asks the database for just that one.
  def latest_lab_session
    lab_sessions.loaded? ? lab_sessions.max_by(&:id) : lab_sessions.newest_first.first
  end

  # The user's newest session in one space. Reads the loaded sessions, as latest_lab_session does.
  def latest_lab_session_in(space)
    return lab_sessions.where(space: space).newest_first.first unless lab_sessions.loaded?

    lab_sessions.select { |session| session.space_id == space.id }.max_by(&:id)
  end

  # The visit before the newest one; nil for a first visit. Reads the loaded sessions so
  # a listing of many users preloads them once.
  def previous_lab_session
    lab_sessions.sort_by(&:id).second_to_last
  end

  # How many visits to the space were recorded in the two calendar months up to now, both ends
  # included. Counts the loaded sessions, so a listing of many users preloads them once.
  def visits_in_past_two_months(space)
    window = 2.months.ago..Time.current
    lab_sessions.to_a.count { |session| session.space_id == space.id && window.cover?(session.created_at) }
  end

  # ============================================
  # Instance Methods - Certifications & Training
  # ============================================

  # Trainings with no active certification (see held_training_ids).
  def remaining_trainings
    Training.where.not(id: held_training_ids).order(:id)
  end

  # Holds an active certification in a training whose English name contains "Shop Fundamentals"
  # (any case), earned in a training session or through a proficient project.
  def shop_fundamentals_certified?
    Training.where(id: held_training_ids).where("name_en ILIKE ?", "%shop fundamentals%").exists?
  end

  # The training requirements are all met by the given held [training_id, level] pairs; a page
  # checking many requirements reads them once with held_training_levels.
  def has_requirements?(training_reqs, held = nil)
    return training_reqs.all? { |treq| has_training?(treq.training_id, treq.level) } if held.nil?

    training_reqs.all? { |treq| held.include?([treq.training_id, treq.level]) }
  end

  # The certifications a dashboard row lists for this space: those for trainings given in the
  # space, or in the CEED space all of them. Works on loaded certifications (see
  # Space#with_signed_in_row_data), so a table reads them in a fixed number of queries.
  def certifications_in(space)
    return certifications if space.ceed?

    certifications.select { |certification| certification.training.spaces.include?(space) }
  end

  def has_training?(training_id, level)
    certifications.joins(:training).exists?(
      trainings: { id: training_id },
      certifications: { level: level }
    )
  end

  # ============================================
  # Instance Methods - Volunteer
  # ============================================

  def get_total_cc
    cc_moneys.sum(:cc)
  end

  # The CC balances of many users in one query: { user_id => sum of cc_moneys.cc }, 0 for a
  # user without rows (same values as get_total_cc).
  def self.cc_balances(user_ids)
    Hash.new(0).merge!(CcMoney.where(user_id: user_ids).group(:user_id).sum(:cc))
  end

  # Approved volunteer hours of the user; the rule lives in VolunteerHour.approved_hours_total.
  def get_total_hours
    volunteer_hours.approved_hours_total
  end

  # ============================================
  # Instance Methods - Membership
  # ============================================

  # The paid, unexpired membership that ends last. Reads the loaded memberships, so a listing of
  # many users preloads them once; otherwise asks the database for just that one.
  def active_membership
    return memberships.active.first unless memberships.loaded?

    memberships.select(&:active?).max_by(&:end_date)
  end

  def has_active_membership?
    active_membership.present? && active_membership.active?
  end

  # Has signed the walk-in safety sheet of at least one space.
  def signed_walk_in_safety_sheet?
    walk_in_safety_sheets.exists?
  end

  # ============================================
  # Instance Methods - Department & Identity
  # ============================================

  def department
    return nil unless program.present?
    
    program_alt = program.gsub(' in', '')
    UniProgram
      .where(program: program)
      .or(UniProgram.where(program: program_alt))
      .order(active: :desc, department: :asc, level: :asc)
      .pick(:department)
  end

  # The identity and, for students, the year of study, worded in the current language:
  # "2nd Year Undergraduate", "Étudiant de premier cycle, 2e année".
  def identity_readable
    return "" if identity.blank?

    name = I18n.t(identity, scope: "users.identity_readable.identities", default: identity.humanize)
    year = current_year_of_study.to_i
    return name unless student? && year.positive?

    I18n.t(
      "users.identity_readable.student_year",
      count: year,
      ordinal: year.ordinalize,
      identity: name
    )
  end

  # The user's web address when it starts with http:// or https:// followed by a host, or nil. The stored value is
  # returned as it is (the url validation already refuses quotes, angle brackets and spaces).
  def web_address
    url if url.to_s.match?(%r{\Ahttps?://[^/\s]+}i)
  end

  private

  def serialize_computed_values(hash, cc_balance)
    hash["year_of_study"] = current_year_of_study if hash.key?("year_of_study")
    hash["wallet"] = cc_balance || get_total_cc if hash.key?("wallet")
    hash
  end

  # One read for the spaces already assigned, then one row per missing space, so each new row still gets its
  # calendar colour. A row another request adds at the same moment is found and reused.
  def add_listed_spaces!(space_ids)
    raise SpacesNotAssignedError, self unless Space.where(id: space_ids).count == space_ids.uniq.size

    add_missing_staff_spaces(space_ids)
  end

  # This user's row under the row lock the guard uses (GUARD_LOCK_MODE), deleted accounts included.
  def locked_row
    self.class.unscoped.where(id: id).lock(GUARD_LOCK_MODE)
  end

  # The stored [locked, locked_until], read under the row lock, so a lock or unlock decides whether it changes
  # anything from the row as it is, not from a stale copy. nil when the row is gone.
  def stored_lock
    locked_row.pick(:locked, :locked_until)
  end

  # The stored row holds an admin lock (no end, or beyond the failed-login lockout's ceiling).
  def admin_locked_in_database?
    locked, locked_until = stored_lock
    locked == true && (locked_until.nil? || locked_until > TIMED_LOCKOUT_CEILING.from_now)
  end

  # Runs the block in a transaction and records the spaces it added and removed, if any. The user row is locked
  # first, so two admins changing the same member's spaces run one after the other and each records only its own
  # change.
  def recording_space_changes(by, space_ids)
    transaction do
      locked_row.load
      hold_spaces(space_ids)
      before = StaffSpace.where(user_id: id).pluck(:space_id)
      yield
      after = StaffSpace.where(user_id: id).pluck(:space_id)
      record_space_changes(by, added: after - before, removed: before - after)
    end
  end

  # The spaces this change may touch (those chosen and those assigned now), held before any assignment row is:
  # deleting a space holds the space and then its assignments, so taking them in the other order could deadlock.
  # FOR KEY SHARE, which a new assignment takes anyway: only a deletion is waited for.
  def hold_spaces(space_ids)
    Space.where(id: space_ids).or(Space.where(id: staff_spaces.select(:space_id))).lock("FOR KEY SHARE").load
  end

  # Each space as id and name, as it is named now: the history shows the name it had when it changed.
  def record_space_changes(by, added:, removed:)
    return if added.empty? && removed.empty?

    names = Space.where(id: added + removed).pluck(:id, :name).to_h
    named = ->(ids) { ids.sort.map { |space_id| { id: space_id, name: names[space_id] } } }
    record_change!(:spaces_changed, by, added: named.call(added), removed: named.call(removed))
  end

  def add_missing_staff_spaces(space_ids)
    (space_ids.uniq - staff_spaces.where(space_id: space_ids).pluck(:space_id)).each do |id|
      StaffSpace.create_or_find_by(space_id: id, user: self)
    end
  end

  def revoke_booking_access(by:, reason:)
    user_booking_approvals.approved.each { |other| other.revoke!(by: by, reason: reason) }
    # update_column on purpose: revoking must work even when the user record fails validation.
    update_column(:booking_approval, false)
  end

  # Newest first, ties broken by id.
  def latest_booking_request(requests = user_booking_approvals)
    requests.reorder(created_at: :desc, id: :desc).first
  end

  # An approval describes the access only while the user still holds it; any other answer always does.
  def describes_booking_access?(request)
    request.present? && (booking_approval? || request.pending? || request.ended?)
  end

  def approvable_booking_request(request_id)
    return user_booking_approvals.find(request_id) if request_id

    pending_booking_request || user_booking_approvals.build
  end

  # True when the user holds access and it is already on record as granted: the request is approved,
  # or it is new and an earlier request was approved.
  def booking_access_on_record?(request)
    return false unless booking_approval?

    request.approved? || (request.new_record? && user_booking_approvals.approved.exists?)
  end

  def username_not_reserved
    errors.add(:username, :reserved) if ReservedUsernames.include?(username)
  end

  # ============================================
  # Private Methods
  # ============================================

  # The ONE UPDATE behind every bump: token_version + 1 and `values` (column => value,
  # not read from the instance, so attr_readonly columns can be written too) with
  # updated_at. `extra_where` is an optional [sql, *binds] condition on the row as it
  # was. Returns [new token_version, updated_at], or nil when no row matched.
  def write_and_bump_token_version(values, from_version: nil, extra_where: nil, stamp: Time.current)
    conn = self.class.connection
    values = values.merge(updated_at: stamp)
    assignments = values.keys.map { |column| "#{conn.quote_column_name(column)} = ?" }
    where_sql = +"id = ?"
    binds = [id]
    if from_version
      where_sql << " AND deleted = false AND token_version = ?"
      binds << from_version
    end
    if extra_where
      where_sql << " AND #{extra_where.first}"
      binds.concat(extra_where.drop(1))
    end
    sql = self.class.sanitize_sql_array(
      ["UPDATE #{conn.quote_table_name(self.class.table_name)} SET token_version = token_version + 1, " \
       "#{assignments.join(', ')} WHERE #{where_sql} RETURNING token_version",
       *values.values, *binds]
    )
    # select_value is a read API: never let the query cache answer this write.
    # (Rails 8.1 already clears the cache on write SQL; this is belt and braces.)
    new_version = self.class.uncached { conn.select_value(sql) }
    new_version && [new_version, values[:updated_at]]
  end

  # Syncs the instance to the row the bump just wrote (clean, no pending change) and
  # schedules the revocation side effects. `values` are the columns that were written.
  def apply_bumped_row((new_version, updated_at), values)
    # attributes written from the database state, not assigned: attr_readonly columns
    # (deactivated_at) cannot be assigned on a persisted record
    values.each { |column, value| @attributes.write_from_database(column.to_s, value) }
    @attributes.write_from_database("token_version", new_version)
    @attributes.write_from_database("updated_at", updated_at)
    # After the real commit when called inside a caller's transaction (a rolled-back
    # change must not drop connections, and a reconnect must see the new state).
    # The sockets are closed first (the access cut that matters), then the refresh
    # token rows are marked revoked (bookkeeping).
    ActiveRecord.after_all_transactions_commit do
      disconnect_cable!
      begin
        ApiRefreshToken.revoke_all_for!(id)
      rescue StandardError => e
        Rails.error.report(e, handled: true)
      end
    end
    self
  end

  # Deactivates (deactivated_at = now) or reactivates (NULL) and bumps token_version
  # in ONE UPDATE, only when the account is not already in that state (deactivating an
  # already deactivated row keeps its original time). Returns true when it changed, false
  # when it already was (nothing bumped, nothing revoked).
  #
  # Unlike bump_token_version!(from_version:), which returns false and leaves the
  # instance alone when its compare-and-set matches nothing, a no-match here has TWO
  # possible causes (the row already is in that state, or it is gone) and the caller is
  # handed an instance that must tell the truth about `deactivated_at`, so it reads the
  # row back; only the missing-row error is shared (raise_missing_row!).
  def change_deactivation!(deactivate)
    # ONE captured time: deactivated_at and updated_at are the same instant.
    stamp = Time.current
    value = deactivate ? stamp : nil
    differs = deactivate ? "deactivated_at IS NULL" : "deactivated_at IS NOT NULL"
    written = write_and_bump_token_version({ deactivated_at: value }, extra_where: [differs], stamp: stamp)
    unless written
      current = self.class.uncached { self.class.unscoped.where(id: id).pick(:deactivated_at, :token_version) }
      raise_missing_row! unless current

      @attributes.write_from_database("deactivated_at", current[0])
      @attributes.write_from_database("token_version", current[1])
      return false
    end

    apply_bumped_row(written, { deactivated_at: value })
    true
  end

  # The ids of the trainings the user holds an active certification in, whether it was earned in
  # a training session or through a proficient project. One query; a certification with neither
  # (legacy/orphaned rows) simply holds no training.
  def held_training_ids
    certifications
      .left_joins(:training_session, proficient_project_session: :proficient_project)
      .pluck("training_sessions.training_id", "proficient_projects.training_id")
      .flatten.compact
  end

  def raise_missing_row!
    raise ActiveRecord::RecordNotFound, "#{self.class.name} #{id} no longer exists"
  end

  def translate_faculty
    self.faculty = FACULTY_TRANSLATIONS[faculty] if FACULTY_TRANSLATIONS.key?(faculty)
  end
end
