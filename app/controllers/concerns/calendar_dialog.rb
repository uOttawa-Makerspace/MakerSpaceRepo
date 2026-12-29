# frozen_string_literal: true

# How the calendar dialogs answer a save or a delete. A Turbo form gets a stream: a save shows the flash, closes the
# dialog and refetches the calendar; a refusal (an alert) shows it inside the open dialog, keeping what was typed. Any
# other request is redirected back to the page it came from, or to the admin calendar (see `after_dialog_path`).
module CalendarDialog
  extend ActiveSupport::Concern

  private

  # A redirect carries the messages to the next page; a stream shows them in this response only.
  def dialog_done(notice: nil, alert: nil)
    respond_to do |format|
      format.html { redirect_to after_dialog_path, notice: notice, alert: alert }
      format.turbo_stream do
        { notice: notice, alert: alert }.compact.each { |kind, text| flash.now[kind] = text }
        render alert ? "calendar_dialog/refused" : "calendar_dialog/done"
      end
    end
  end

  # The answer to a save that `ok` says worked: the notice, or the record's validation messages after `key`.
  def dialog_saved(ok, notice, record, key)
    ok ? dialog_done(notice: notice) : dialog_done(alert: validation_message(record, key))
  end

  def after_dialog_path
    url_from(request.referer) || admin_calendar_index_path
  end

  # The start of the occurrence the dialog was opened on (`start_date`), as UTC; nil when it posts no usable one.
  def opened_occurrence_start = parse_time(params[:start_date])

  def unreadable_occurrence_start? = params[:start_date].present? && !opened_occurrence_start

  # The answers to "update this": for a `start_date` that is no time, as to a delete that names none, and for a day
  # the series no longer has.
  def refuse_unreadable_start = dialog_done(alert: t("admin_events.start_date_required"))

  def refuse_gone_occurrence = dialog_done(alert: t("admin_events.occurrence_gone"))

  # Cuts the series of `record` (change: :without_occurrence or :ending_before) at the occurrence the dialog was
  # opened on (`start_date`), saving `attributes` with it. False, and nothing saved, when the dialog sent no usable
  # start. The rule is read again under the row's lock, so a cut made since `record` was loaded is not written over.
  def shorten_series(record, change, **attributes)
    start = opened_occurrence_start
    return false unless start

    record.with_lock do
      rule = RecurrenceRule.new(record.recurrence_rule, record.start_time).public_send(change, start)
      record.update!(recurrence_rule: rule, **attributes)
    end
  end

  # The answer to a cut of a series whose stored rule cannot be expanded: nothing changes ("all" still deletes it), and
  # the alert says what the rule's validation says of it.
  def refuse_unreadable_series(record, key)
    record.errors.add(:recurrence_rule, RecurrenceRuleValidator.error_for(record.recurrence_rule))
    dialog_done(alert: validation_message(record, key))
  end

  # The time as UTC, or nil when the text is missing or not a time.
  def parse_time(time_string)
    return nil if time_string.blank?

    Time.parse(time_string).utc
  rescue ArgumentError
    nil
  end
end
