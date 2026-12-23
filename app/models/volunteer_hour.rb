# frozen_string_literal: true

# Hours a volunteer worked on a task. A row is written, approved, when staff approve the volunteer's task request.
# Rows logged by hand until January 2020 are kept as they are, including the ones still waiting for review.
class VolunteerHour < ApplicationRecord
  include ApprovableByOthers

  # The most hours a task can award (volunteer_tasks.hours is a decimal(5, 2)), and how a number of hours is typed.
  MAX_HOURS = BigDecimal("999.99")
  HOURS_FORMAT = /\A(?:\d+(?:\.\d{1,2})?|\.\d{1,2})\z/

  belongs_to :user, optional: true
  belongs_to :volunteer_task
  validates :date_of_task, presence: true

  scope :approved, -> { where(approval: true) }
  scope :rejected, -> { where(approval: false) }
  scope :processed, -> { where(approval: [false, true]) }
  scope :with_task, -> { includes(:volunteer_task) }

  # The typed text as a number of hours a row may be corrected to, or nil. 0 takes a wrong award back: rows are
  # never deleted.
  def self.hours_from(text)
    text = text.to_s.strip
    return unless text.match?(HOURS_FORMAT)

    hours = BigDecimal(text)
    hours if hours <= MAX_HOURS
  end

  # An admin may correct an approved row, unless the hours are their own.
  def correctable_by?(user)
    user.admin? && approval? && approvable_by?(user)
  end

  # Replaces the hours of this row and records the change in the volunteer's history, in one transaction under
  # the row's lock. `seen` is the value the form was drawn with: when another value is stored by now, somebody
  # else corrected the row first and this correction is refused, whatever was typed. The value already stored
  # changes and records nothing. Returns false, with the reason in errors, when the correction is refused.
  def correct(text, seen:, by:)
    hours = self.class.hours_from(text)

    with_lock do
      next true if hours && hours == total_time
      next refuse(:correction_outdated, current: total_time) if BigDecimal(seen.to_s, exception: false) != total_time
      next refuse(:correction_invalid) unless hours

      record_correction(hours, by)
    end
  end

  # The member who worked the hours, also when the account was deleted.
  def member
    User.including_deleted.find(user_id)
  end

  # Approved hours of each of the users, in one query: { user_id => total }. A user without approved hours
  # reads as zero.
  def self.approved_totals_for(user_ids)
    Hash.new(BigDecimal(0)).merge(approved.where(user_id: user_ids).group(:user_id).sum(:total_time))
  end

  # Approved hours of the rows in the current scope, added up in one query: the one rule for a user's approved
  # total. A SQL sum ignores limit and offset, so one page of a list still totals the whole list.
  # An empty scope reads as a decimal 0.
  def self.approved_hours_total
    approved.sum(:total_time)
  end

  # Approved and rejected hours of each of the users with their tasks, approved first, then the newest, in one
  # query: { user_id => [hours] }. A user without such hours reads as an empty list.
  def self.reviewed_for(user_ids)
    rows = processed.with_task.where(user_id: user_ids).order(approval: :desc, date_of_task: :desc, id: :desc)
    Hash.new { [] }.merge(rows.group_by(&:user_id))
  end

  def self.create_volunteer_hour_from_approval(
    volunteer_task_id,
    volunteer_id,
    hours,
    date_of_task
  )
    create(
      volunteer_task_id: volunteer_task_id,
      user_id: volunteer_id,
      total_time: hours,
      date_of_task: date_of_task,
      approval: true
    )
  end

  private

  def refuse(reason, **values)
    errors.add(:base, reason, **values)
    false
  end

  # Only the hours change. The CC money of the same task request is left as it is.
  def record_correction(hours, by)
    from = total_time
    return false unless update(total_time: hours)

    member.record_change!(
      :volunteer_hours_corrected, by,
      volunteer_hour_id: id, volunteer_task_id: volunteer_task_id, task_title: volunteer_task.title,
      from: from.to_s, to: hours.to_s
    )
    true
  end
end
