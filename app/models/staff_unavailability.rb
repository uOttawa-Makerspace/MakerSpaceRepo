class StaffUnavailability < ApplicationRecord
  include Reschedulable

  # What keeps a person away in a window: the occurrences, and how many of their linked calendars could not be read, so
  # that what those hold is missing. Only a calendar that failed as a whole is counted: entries left out of a calendar
  # that was read are only in the error reports.
  Absences = Data.define(:occurrences, :unreadable_calendars) do
    # Those of the `planned` occurrences that overlap one of these.
    def clashing(planned) = planned.select { |plan| occurrences.any? { |away| away.overlaps?(plan) } }
  end
  NO_ABSENCES = Absences.new(occurrences: [], unreadable_calendars: 0)

  belongs_to :user

  validates :start_time, :end_time, presence: true
  validate :start_time_must_be_before_end_time
  validates :recurrence_rule, recurrence_rule: true, if: :will_save_change_to_recurrence_rule?
  validate :weekly_frequency_must_contain_days

  def start_time_must_be_before_end_time
    return unless start_time.present? && end_time.present? && start_time >= end_time
      errors.add(:start_time, :before_end_time)
  end

  # Takes the occurrence starting at `excluded` out of this series and saves `attributes` as a one-off entry of the same
  # user in its place. Both happen or neither does; a refusal raises RecordInvalid for the record that was refused.
  # False, and nothing saved, when the occurrence the dialog was opened on (`opened`) is gone.
  def split_out_occurrence!(excluded, opened: nil, **attributes)
    with_lock do
      return false unless opened.nil? || occurs_at?(opened)

      update!(recurrence_rule: rule_without(excluded))
      self.class.create!(**attributes, user_id: user_id)
      true
    end
  end

  # Its occurrences in the window (a CalendarWindow) as the calendar pages draw them: `row` (title, page properties) with
  # each occurrence's times and id, plus what the dialogs edit it by: type, staff member, record id, whether an admin
  # made it, and a series' repeat (nil for a single entry, and for a repeat that cannot be read, which is marked
  # `unreadableSeries`). An imported (ICS) entry carries none of these.
  def feed_rows(window, row)
    occurrences, unreadable = expand(window)
    repeating = recurrence_rule.present? && !unreadable
    props = { eventType: "unavailability", userId: user_id, recordId: id, isAdminCreated: title&.include?("(Admin)"),
              series: (dialog_repeat if repeating) }
    props[:unreadableSeries] = true if unreadable
    row = row.merge(extendedProps: row[:extendedProps].merge(props))
    occurrences.map { |occurrence| occurrence.feed_row(id, row, id_per_start: repeating) }
  end

  # Its occurrences that overlap the window (a CalendarWindow), expanded by RecurringSeries.
  def occurrences_in(window) = expand(window).first

  # The Absences of each of `user_ids` (ids or users) over the time the `planned` occurrences span, by user id.
  def self.absences_during(user_ids, planned)
    return {} if planned.empty?

    absences_in(user_ids, CalendarWindow.new(planned.first.starts_at, planned.last.ends_at))
  end

  # The Absences in the window of each of `user_ids`, from their stored unavailabilities and linked calendars, by user id.
  def self.absences_in(user_ids, window)
    stored = window.records(where(user_id: user_ids)).to_a.group_by(&:user_id)
    linked = StaffExternalUnavailability.where(user_id: user_ids).to_a.group_by(&:user_id)
    (stored.keys | linked.keys).index_with { |id| absences(stored.fetch(id, []), linked.fetch(id, []).map(&:fetch_calendar), window) }
  end

  def self.absences(stored, calendars, window)
    Absences.new(occurrences: (stored + calendars).flat_map { |source| source.occurrences_in(window) },
                 unreadable_calendars: calendars.count(&:failed?))
  end
  private_class_method :absences

  def weekly_frequency_must_contain_days
    if recurrence_rule.present? && recurrence_rule.include?("FREQ=WEEKLY") && !recurrence_rule.include?("BYDAY")
      errors.add(:recurrence_rule, :weekly_needs_days)
    end
  end

  private

  # The occurrences in the window, and whether the repeat rule cannot be read: it is then drawn once, at its own start.
  def expand(window)
    [RecurringSeries.for_record(self).occurrences_in(window), false]
  rescue *RecurringSeries::UNREADABLE_RULE => e
    Rails.error.report(e, context: { unavailability_id: id }) # reported, not raised: the rest of the calendar still loads
    [RecurringSeries.for_record(self, rule: nil).occurrences_in(window), true]
  end
end
