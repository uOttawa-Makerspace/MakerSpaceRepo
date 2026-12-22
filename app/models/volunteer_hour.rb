# frozen_string_literal: true

# Hours a volunteer worked on a task. A row is written, approved, when staff approve the volunteer's task request.
# Rows logged by hand until January 2020 are kept as they are, including the ones still waiting for review.
class VolunteerHour < ApplicationRecord
  belongs_to :user, optional: true
  belongs_to :volunteer_task
  validates :date_of_task, presence: true

  scope :approved, -> { where(approval: true) }
  scope :rejected, -> { where(approval: false) }
  scope :processed, -> { where(approval: [false, true]) }
  scope :with_task, -> { includes(:volunteer_task) }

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

  # Hours of every row, by review state, in one query: requested (all hours, pending included), approved and
  # rejected, each a decimal (0.0 when there are none).
  def self.totals_by_approval
    by_approval = group(:approval).sum(:total_time)
    {
      requested: by_approval.values.sum(BigDecimal(0)),
      approved: by_approval.fetch(true, BigDecimal(0)),
      rejected: by_approval.fetch(false, BigDecimal(0))
    }
  end

  # Approved and rejected hours of each of the users with their tasks, approved first, in one query:
  # { user_id => [hours] }. A user without such hours reads as an empty list.
  def self.reviewed_for(user_ids)
    Hash.new { [] }.merge(processed.with_task.where(user_id: user_ids).order(approval: :desc).group_by(&:user_id))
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
end
