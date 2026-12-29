# frozen_string_literal: true

class VolunteerTaskRequest < ApplicationRecord
  include ApprovableByOthers
  include SearchableByText

  belongs_to :volunteer_task, optional: true
  belongs_to :user, optional: true
  # Also a deleted account, which the request pages still list and staff still answer.
  include DisplayUser
  display_user_for :user

  # The hours paid for this request (see pay_award): the row of the same member and task that carries the time the
  # request was made.
  has_one :award, -> { approved }, class_name: "VolunteerHour",
                                   foreign_key: %i[user_id volunteer_task_id date_of_task],
                                   primary_key: %i[user_id volunteer_task_id created_at],
                                   inverse_of: false, dependent: nil

  scope :approved, -> { where(approval: true) }
  scope :rejected, -> { where(approval: false) }
  scope :not_processed, -> { where(approval: nil) }
  scope :processed, -> { where(approval: [false, true]) }

  def status
    if approval == true
      "Approved"
    elsif approval == false
      "Not Approved"
    else
      "Not accessed"
    end
  end

  def volunteer_task_join
    volunteer_task
      &.volunteer_task_joins
      &.joined
      &.where(user_id: user_id)
      &.last
  end

  # The hours stored for the member when this request was paid, as an admin may have corrected them since; 0 when
  # nothing was paid, so a line never shows hours the member's total does not count.
  def hours
    award&.total_time || 0
  end

  # True when the requester already holds the CC money award for this task.
  def award_paid?
    CcMoney.exists?(user_id: user_id, volunteer_task_id: volunteer_task_id)
  end

  # Pays the task's CC money and hours to the requester, at most once per user and task whatever the approval
  # history or the number of requests (CC money rows are only created here). The check and the payment run under
  # the volunteer's row lock, so two requests of one user for one task approved at the same moment pay once; the
  # unique index on cc_moneys is the backstop, and an award it refuses counts as already paid. The CC money and the
  # hours are paid together: a row the database or a validation refuses raises RecordInvalid, which rolls back the
  # other row, so a rerun pays both. The lock leaves the row open to foreign keys: completing a join holds the
  # approver's row that way, so two staff approving each other would otherwise each wait for the other.
  def pay_award
    display_user.with_lock(User::GUARD_LOCK_MODE) { pay_hours if !award_paid? && pay_cc_money }
  end

  # Stores the member's request for the task's hours unless one is open or approved (a rejected one may be sent
  # again). Decided under the member's row lock, as pay_award does, so two asks at the same moment store one.
  # Returns the new request, unsaved with its errors when it could not be saved, or nil when there already is one.
  def self.file_for(user, volunteer_task)
    user.with_lock(User::GUARD_LOCK_MODE) do
      asked = where(user: user, volunteer_task: volunteer_task, approval: [nil, true])
      new(user: user, volunteer_task: volunteer_task).tap(&:save) unless asked.exists?
    end
  end

  # The requests whose user name, username, task title or space name contain the text typed
  # (see SearchableByText); a blank text keeps every request.
  def self.filter_by_attribute(value)
    left_outer_joins(:display_user, volunteer_task: :space)
      .matching_text(value, "users.name", "users.username", "volunteer_tasks.title", "spaces.name")
  end

  private

  # Pays the CC money; false when the unique index refused it (already paid), raises when the row is invalid.
  def pay_cc_money
    cc_money = CcMoney.create_cc_money_from_approval(volunteer_task_id, user_id, volunteer_task.cc)
    return false if cc_money.nil?

    raise ActiveRecord::RecordInvalid, cc_money unless cc_money.persisted?

    true
  end

  def pay_hours
    hour = VolunteerHour.create_volunteer_hour_from_approval(volunteer_task_id, user_id, volunteer_task.hours,
                                                             created_at)
    raise ActiveRecord::RecordInvalid, hour unless hour.persisted?
  end
end
