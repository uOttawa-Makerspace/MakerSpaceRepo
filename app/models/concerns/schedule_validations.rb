# frozen_string_literal: true

# What an entry's times and repeat have to be, for the models with both to name in `validate`.
module ScheduleValidations
  private

  def start_time_must_be_before_end_time
    return unless start_time.present? && end_time.present? && start_time >= end_time

    errors.add(:start_time, :before_end_time)
  end

  def weekly_frequency_must_contain_days
    return unless recurrence_rule.present? && recurrence_rule.include?("FREQ=WEEKLY")
    return if recurrence_rule.include?("BYDAY")

    errors.add(:recurrence_rule, :weekly_needs_days)
  end
end
