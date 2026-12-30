# frozen_string_literal: true

# How the calendar dialogs answer a save or a delete. A Turbo form gets a stream: a save shows the flash, closes the
# dialog and refetches the calendar; a refusal (an alert) shows it inside the open dialog, keeping what was typed. Any
# other request is redirected back to the page it came from, or to the admin calendar (see `after_dialog_path`).
module CalendarDialog
  extend ActiveSupport::Concern

  # What a dialog names, and what it says when that is not there (any more). An entry that is somebody else's is
  # refused under its model's name, so it is answered the same way.
  GONE = {
    "Event" => "calendar_dialog.entry_gone",
    "StaffUnavailability" => "calendar_dialog.entry_gone",
    "User" => "calendar_dialog.person_gone"
  }.freeze

  included do
    rescue_from ActiveRecord::RecordNotFound, with: :refuse_gone_entry
  end

  private

  # A save or delete from a dialog of an entry, or for a person, that is not there (any more) is refused inside the
  # dialog. Any other request, and anything else that is missing, gets the application's 404.
  def refuse_gone_entry(error)
    message = GONE[error.model]
    return record_not_found(error) unless message && request.format.turbo_stream?

    with_request_locale { dialog_done(alert: t(message)) }
  end

  # A redirect carries the messages to the next page; a stream shows them in this response only.
  # `reveal` brings the message into the window of a page scrolled past it.
  def dialog_done(notice: nil, alert: nil, reveal: false)
    respond_to do |format|
      format.html { redirect_to after_dialog_path, notice: notice, alert: alert }
      format.turbo_stream do
        { notice: notice, alert: alert }.compact.each { |kind, text| flash.now[kind] = text }
        render alert ? "calendar_dialog/refused" : "calendar_dialog/done", locals: { reveal: reveal }
      end
    end
  end

  # "Update all events" is read as sent even for an entry that repeats no more: the page that sent it showed a series.
  def update_scope_of(record)
    record.recurrence_rule.present? || params[:update_scope] == "all" ? params[:update_scope] : "non-recurring"
  end

  # Saves `record` as the scope of the save says; each controller defines the three saves.
  def update_by_scope(record)
    case update_scope_of(record)
    when "non-recurring" then update_single_entry
    when "all" then update_series
    when "this" then update_this_occurrence
    when nil then refuse_changed_entry # posted by the dialog of an entry that did not repeat
    else dialog_done(alert: "Invalid update scope.")
    end
  end

  # Whether a page that showed a series would make this single entry one again: it posts "this" with a repeat to store.
  # A page opened before single entries stopped posting "this" is refused too, until it is refreshed.
  def series_page_repeat?(posted)
    params[:update_scope] == "this" && posted.present? && !keep_dialog_repeat?
  end

  # Whether the dialog sent its time fields as it filled them from the clicked entry.
  def keep_dialog_times? = params[:keep_series_times] == "1"

  # Whether the dialog sent its repeat fields as it filled them.
  def keep_dialog_repeat? = params[:keep_series_repeat] == "1"

  # The day "Update all events" has to find its series on: the one the dialog was opened on, when its times were changed.
  def day_of_changed_times = (opened_occurrence_start unless keep_dialog_times?)

  # What a save writes of the repeat: nothing (nil) when the dialog sent its repeat fields as it filled them, so the
  # stored one stays, else the posted one, `posted`, for a save that starts at `start`.
  def series_repeat(record, posted, start)
    return if keep_dialog_repeat?

    { recurrence_rule: RecurrenceRule.new(record.recurrence_rule, record.start_time).with_time_from(posted, at: start) }
  end

  def after_dialog_path
    url_from(request.referer) || admin_calendar_index_path
  end

  # The start of the occurrence the dialog was opened on (`start_date`), as UTC; nil when it posts no usable one.
  def opened_occurrence_start = parse_time(params[:start_date])

  def unreadable_occurrence_start? = params[:start_date].present? && !opened_occurrence_start

  # The answers for a `start_date` that is missing or no time, and for an entry that is not what the dialog showed.
  def refuse_unreadable_start = dialog_done(alert: t("admin_events.start_date_required"))

  def refuse_changed_entry = dialog_done(alert: t("calendar_dialog.entry_changed"))

  # A delete of an entry that does not repeat. A page that still shows it as a series names one of that series' days,
  # which has to be the entry's own: yields the day named, or nil for "All events", for the delete to check.
  def removing_opened_day
    every_day = params[:scope] == "all"
    return refuse_unreadable_start if !every_day && unreadable_occurrence_start?

    yield((opened_occurrence_start unless every_day))
  end

  # Cuts the series of `record` (change: :without_occurrence or :ending_before) at the occurrence the dialog was
  # opened on (`start_date`), saving `attributes` with it, and yields. Without a usable start, and for a day the series
  # no longer has, the answer is the refusal and nothing is saved.
  def shorten_series(record, change, failed:, **attributes)
    start = opened_occurrence_start
    return refuse_unreadable_start unless start

    return unless save_or_refuse(failed) { record.cut_series!(change, start, **attributes) }

    yield
  rescue *RecurringSeries::UNREADABLE_RULE
    refuse_unreadable_series(record, failed)
  end

  # Runs the write and returns true. When a record in it is refused (the text at `key` and the record's messages), or
  # the write answers false because the entry was changed since, answers with the refusal and returns false; nothing
  # was kept.
  def save_or_refuse(key)
    return true if yield

    refuse_changed_entry
    false
  rescue ActiveRecord::RecordInvalid => e
    dialog_done(alert: validation_message(e.record, key))
    false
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
