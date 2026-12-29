# frozen_string_literal: true

class LabSession < ApplicationRecord
  include DateRangeFilterable

  # A visit belongs to its user even after the account was soft-deleted: the history stays complete.
  belongs_to :user, -> { including_deleted }, optional: true
  belongs_to :space, optional: true

  # Gets most recent active session for a user id
  # for all spaces. For a specific space scope it with .where(space_id:)
  # or null if user is not signed in anywhere
  # A sign in ends the user's visits in other spaces, but older rows can overlap, so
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

  # Signs the user in to the space for LENGTH. A person is in one space at a time: the sessions they have running
  # in other spaces end, also when they were already in this one. Idempotent: a user who is already in the space
  # keeps their session. Returns true when a session was created; raises when it cannot be saved.
  def self.sign_in(user, space, mac_address: nil)
    created, left_space_ids = move_into(user, space, mac_address)
    announce_departures(left_space_ids.index_with(user))
    created
  end

  # sign_in for several users, telling each space they left once, however many left it. When one sign in raises,
  # the spaces left by those before it are still told.
  def self.sign_in_all(users, space)
    departures = {}
    users.each do |user|
      _created, left_space_ids = move_into(user, space, nil)
      left_space_ids.each { |space_id| departures[space_id] = user }
    end
  ensure
    announce_departures(departures)
  end

  # One sign in, in a transaction that locks the user's row, so two requests for one user run one after the other.
  # Returns whether a session was created, and the ids of the spaces left.
  def self.move_into(user, space, mac_address)
    transaction do
      lock_user(user)
      left_space_ids = leave_other_spaces(user, space)
      # The visits elsewhere have just ended, so one still running is in this space.
      created = active.where(user: user).none?
      if created
        now = Time.current
        create!(user_id: user.id, space_id: space.id, mac_address: mac_address, sign_in_time: now, sign_out_time: now + LENGTH)
      end
      [created, left_space_ids]
    end
  end
  private_class_method :move_into

  # Ends the user's active sessions outside this space. Returns the ids of the spaces they were in.
  def self.leave_other_spaces(user, space)
    elsewhere = where(user: user).where(arel_table[:space_id].is_distinct_from(space.id))
    left_space_ids = elsewhere.active.pluck(:space_id)
    end_active_sessions(elsewhere)
    left_space_ids
  end
  private_class_method :leave_other_spaces

  # Tells the dashboard of each space somebody left, as a card tap does, once the change is committed.
  # +departures+ is { space id => a user who left it }.
  def self.announce_departures(departures)
    ActiveRecord.after_all_transactions_commit do
      departures.each { |space_id, user| announce_departure(user, space_id) }
    end
  end
  private_class_method :announce_departures

  # A failed redraw is reported and never raised: the sign in is already saved.
  def self.announce_departure(user, space_id)
    StaffDashboardChannel.send_tap_out(user, space_id)
  rescue StandardError => e
    HandledError.report(e, source: "lab_session.announce_departures", space_id: space_id)
  end
  private_class_method :announce_departure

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
