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

  # A repeat that is being set has to make at least one day: one that ends before it starts would be stored and drawn
  # nowhere. What the recurrence validator says of a rule comes first.
  def repeat_must_have_a_day
    return if recurrence_rule.blank? || errors.include?(:recurrence_rule) || start_time.blank? || end_time.blank?

    errors.add(:base, I18n.t("errors.calendar.rule_without_days")) unless leaves_a_day?(recurrence_rule)
  end

  # Whether `rule` still makes a day of this series. One that cannot be expanded is left to its validation.
  def leaves_a_day?(rule)
    starts_at = start_time.in_time_zone(RecurrenceRule::ZONE)
    RecurringSeries.new(rule: rule, starts_at: starts_at, ends_at: end_time).any_occurrence?
  rescue *RecurringSeries::UNREADABLE_RULE
    true
  end
end
