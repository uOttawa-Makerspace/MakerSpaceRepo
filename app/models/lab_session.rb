# frozen_string_literal: true

class LabSession < ApplicationRecord
  include DateRangeFilterable

  # A visit belongs to its user even after the account was soft-deleted: the history stays complete.
  belongs_to :user, -> { including_deleted }, optional: true
  belongs_to :space, optional: true

  # Gets most recent active session for a user id
  # for all spaces. For a specific space scope it with .where(space_id:)
  # or null if user is not signed in anywhere
  # NOTE users can be signed in to multiple spaces
  # this returns a relation list. scope to a space or take 1
  scope :active_for_user,
        ->(user) { active.where(user: user) }

  # A session is active while its sign out time is still ahead; one signed out at exactly now is over.
  scope :active, -> { active_at(Time.zone.now) }

  # Sessions whose sign out time is after the given moment.
  scope :active_at, ->(time) { where(arel_table[:sign_out_time].gt(time)) }

  # A session that is over ended before now. One that ends at exactly now is neither active nor ended.
  scope :ended, -> { where(arel_table[:sign_out_time].lt(Time.zone.now)) }

  # A user's newest session is the one created last (highest id), whichever space it was in.
  scope :newest_first, -> { order(id: :desc) }

  # The latest sign in time in each space, in one query: [[space name, time], ...] by space name. Grouped by the
  # space id, not its name. Sessions without a space are left out.
  def self.last_sign_in_per_space
    joins(:space).group("spaces.id", "spaces.name").order("spaces.name", "spaces.id").maximum(:sign_in_time)
                 .map { |(_id, name), time| [name, time] }
  end

  # { the visitor's shown faculty (see User#shown_faculty) => number of visits }, in one query. A
  # visit with no user counts as unknown. In alphabetical order of the faculty, a missing one last.
  def self.count_by_shown_faculty
    faculty = Arel::Nodes::Case.new.when(User.arel_table[:id].eq(nil)).then("unknown").else(User.shown_faculty_sql)
    left_joins(user: :uoeng_profile).group(faculty).order(faculty).count
  end

  # Whether this session is still running (the same rule as the active scope).
  def active?
    sign_out_time > Time.zone.now
  end

  # Whether this session is over: it ended before now (the pair of active?; one ending exactly now is neither).
  def ended?
    sign_out_time < Time.zone.now
  end

  # Whether this is a running session in the given space.
  def active_in?(space)
    active? && space_id == space.id
  end

  def sign_out
    update(sign_out_time: Time.zone.now) if active?
  end

  # How long a sign in lasts, whichever way it happened (dashboard, API, import, card tap).
  LENGTH = 6.hours

  # Signs the user in to the space for LENGTH. Idempotent: a user who is already
  # in the space keeps their session. The user's row is locked so two requests
  # for one user run one after the other. Returns true when a session was
  # created; raises when it cannot be saved.
  def self.sign_in(user, space, mac_address: nil)
    transaction do
      lock_user(user)
      now = Time.zone.now
      next false if active.where(user_id: user.id, space_id: space.id).exists?

      create!(user_id: user.id, space_id: space.id, mac_address: mac_address, sign_in_time: now, sign_out_time: now + LENGTH)
      true
    end
  end

  # Ends every active session the user has in this space, and none in another
  # space. Idempotent. Returns the number of sessions ended.
  def self.sign_out(user, space)
    transaction do
      lock_user(user)
      end_active_sessions(where(user_id: user.id, space_id: space.id))
    end
  end

  # Ends every active session in the space. Returns the number of sessions ended.
  def self.sign_out_all(space)
    end_active_sessions(where(space_id: space.id))
  end

  def self.end_active_sessions(sessions)
    now = Time.zone.now
    sessions.where(arel_table[:sign_out_time].gt(now)).update_all(sign_out_time: now, updated_at: now)
  end
  private_class_method :end_active_sessions

  def self.lock_user(user)
    User.unscoped.where(id: user.id).lock("FOR NO KEY UPDATE").take
  end
  private_class_method :lock_user

  # Sign out only active sessions This was called sign_out but it conflicted
  # with the one in ApplicationHelper
  def self.sign_out_session
    active.update(sign_out_time: Time.zone.now)
  end
end
