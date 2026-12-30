class Admin::EventsController < AdminAreaController
  include CalendarWindowed
  include CalendarDialog
  layout "admin_area"

  # What destroying an event raises when it is refused or something else still refers to it.
  UNDELETABLE = [ActiveRecord::RecordNotDestroyed, ActiveRecord::InvalidForeignKey].freeze
  # A date as the pickers of the copy dialog write it, in every language.
  ISO_DATE = /(?<!\d)\d{4}-\d{2}-\d{2}(?!\d)/

  before_action :parse_event_times, only: %i[create update]
  before_action :parse_view_range, if: :view_range_action?

  def create
    created = save_or_refuse("failed_saves.event_create") do
      @event = Event.create_with_staff!(
        { **dialog_fields, space_id: event_params[:space_id], recurrence_rule: event_params[:recurrence_rule].presence,
          start_time: @start_time, end_time: @end_time, created_by_id: current_user.id }, staff_ids
      )
    end
    return unless created

    @event.push_to_google_later
    dialog_done(notice: "Event created successfully.")
  end

  def update
    @event = Event.find(params[:id])
    case update_scope_of(@event)
    when "non-recurring" then update_single_event
    when "all" then update_series
    when "this" then update_this_occurrence
    when nil then refuse_gone_occurrence # posted by the dialog of an entry that did not repeat
    else dialog_done(alert: "Invalid update scope.")
    end
  end

  def delete_with_scope
    @event = Event.find(params[:id])
    if @event.recurrence_rule.blank?
      return removing_opened_day { |opened| remove_event("Event deleted.", opened: opened) }
    end

    case params[:scope]
    when "single" then shorten_event_series("This occurrence deleted.", :without_occurrence)
    when "following" then shorten_event_series("This and following deleted.", :ending_before)
    when "all" then remove_event("Event series deleted.")
    else dialog_done(alert: "Invalid delete scope: #{params[:scope]}")
    end
  end

  def json
    return render json: { error: "Space ID is required" }, status: :bad_request if params[:id].blank?

    window = CalendarWindow.bounded(params)
    staff_colors = StaffSpace.colors_in(params[:id])
    # The events the window keeps, with what their rows read, in one query each.
    events = window.records(Event.where(space_id: params[:id])).includes(:course_name, event_assignments: :user).to_a
    Event.preload_title_trainings(events)
    rows = events.flat_map { |event| event.feed_rows(window, staff_colors) }
    by_type = rows.group_by { |row| row.fetch(:extendedProps).fetch(:eventType) }
    render json: by_type.map { |type, of_type| { id: type, events: of_type } }
  end

  # The ids of the drafts of the shown range that publishing and deleting would act on, for the page to count before
  # it asks.
  # The script that asks shows its own message for a refusal, so there is no redirect or flash here.
  def drafts
    range = shown_starts
    return head(:bad_request) unless range

    space_id = params.fetch(:id)
    render json: { publish: Event.drafts_in(space_id, range).map(&:feed_id),
                   delete: Event.deletable_drafts_in(space_id, range).map(&:feed_id) }
  end

  def publish
    params[:id].blank? ? publish_range : publish_one
  end

  def delete_drafts
    space_id = params[:space_id]
    return redirect_back(fallback_location: admin_calendar_index_path, alert: "Space ID is required.") if space_id.blank?

    removals = Event.destroy_drafts!(space_id, @shown_starts)
    removals.each { |copy| Event.remove_from_google_later(copy) }
    redirect_back(fallback_location: admin_calendar_index_path,
      notice: "#{removals.size} draft event(s) deleted. Any recurring events were untouched and must be deleted separately.")
  rescue *UNDELETABLE
    redirect_back(fallback_location: admin_calendar_index_path, alert: t("errors.admin.events.not_deleted"))
  end

  def copy
    source_range = params[:source_range]
    target_date = params[:target_date]
    space_id = params[:space_id]

    if source_range.blank? || target_date.blank? || space_id.blank?
      return redirect_back(fallback_location: admin_calendar_index_path, alert: "Please fill out all fields before copying.")
    end

    dates = copy_dates(source_range, target_date)
    return redirect_back(fallback_location: admin_calendar_index_path, alert: I18n.t("errors.admin.events.copy_dates_invalid")) if dates.nil?

    start_date, end_date, new_start_date = dates
    copied_count = copy_published_events(space_id, start_date.beginning_of_day..end_date.end_of_day, new_start_date.beginning_of_day)
    redirect_back(fallback_location: admin_calendar_index_path,
      notice: "#{copied_count} published event(s) copied to #{new_start_date.to_date}. Recurring events were skipped.")
  rescue ActiveRecord::RecordInvalid => e
    # The copies are made in one transaction, so nothing was copied.
    redirect_back(fallback_location: admin_calendar_index_path, alert: validation_message(e.record, "errors.admin.events.copy_failed"))
  end

  private

  # Publishes the space's drafts that start in the shown range, all or none; each one that cannot be saved is named in
  # an alert. The Google pushes are queued once the publish has committed.
  def publish_range
    space_id = params[:space_id]
    return redirect_back(fallback_location: admin_calendar_index_path, alert: "Space ID is required.") if space_id.blank?

    published, failed = Event.publish_drafts(space_id, @shown_starts, by: current_user)
    published.each(&:push_to_google_later)
    if failed.any?
      redirect_back(fallback_location: admin_calendar_index_path, alert: publish_range_alert(failed))
    else
      redirect_back(fallback_location: admin_calendar_index_path, notice: "#{published.size} event(s) published.")
    end
  end

  def publish_one
    @event = Event.find(params[:id])
    unless @event.publish(by: current_user)
      return dialog_done(alert: validation_message(@event, "failed_saves.event_publish"))
    end

    @event.push_to_google_later
    dialog_done(notice: "Event published successfully.")
  end

  def publish_range_alert(failed)
    failures = failed.map { |event| publish_failure(event) }
    I18n.t("errors.admin.events.publish_range_failed", count: failures.size, failures: failures.to_sentence)
  end

  def publish_failure(event)
    "#{event.title.presence || "Event ##{event.id}"} (#{ErrorSentences.of(event)})"
  end

  # Copies the published, non-recurring events of the space in the range to drafts starting on the new date;
  # returns how many were copied.
  def copy_published_events(space_id, range, new_start_date)
    events_to_copy = Event.where(space_id: space_id, start_time: range, draft: false, recurrence_rule: [nil, ""])
    copied_count = 0
    Event.transaction do
      events_to_copy.find_each do |event|
        copy_event_as_draft(event, range.begin, new_start_date)
        copied_count += 1
      end
    end
    copied_count
  end

  # The range start, range end and target date the user picked, or nil when one is not a date. The range is read for
  # its dates, not for the word between them, which is the page's language's; a single date is a range of one day.
  def copy_dates(source_range, target_date)
    from, to, extra = source_range.to_s.scan(ISO_DATE)
    return if from.nil? || extra

    dates = [from, to || from, target_date].map { |value| parse_copy_date(value) }
    dates unless dates.any?(&:nil?)
  end

  def parse_copy_date(value)
    Time.zone.parse(value.to_s)
  rescue ArgumentError
    nil
  end

  # Parses the posted start and end times once; a missing or unparsable value answers with an alert.
  def parse_event_times
    @start_time = parse_time(event_params[:utc_start_time])
    @end_time = parse_time(event_params[:utc_end_time])
    return if @start_time && @end_time

    dialog_done(alert: t("admin_events.times_required"))
  end

  # delete_drafts, and publish when it publishes a whole range rather than one event
  def view_range_action?
    action_name == "delete_drafts" || (action_name == "publish" && params[:id].blank?)
  end

  def parse_view_range
    @shown_starts = shown_starts
    return if @shown_starts

    redirect_back(fallback_location: admin_calendar_index_path, alert: t("admin_events.dates_required"))
  end

  # The starts of the range the calendar shows, or nil without both of its dates.
  def shown_starts
    from = parse_view_time(params[:view_start_date])
    to = parse_view_time(params[:view_end_date])
    CalendarWindow.starts(from, to) if from && to
  end

  # The calendar sends its view range as local times without an offset, so a value without one is
  # read in the app's time zone. Nil when the value is blank or not a time.
  def parse_view_time(value)
    Time.zone.parse(value.to_s)&.utc
  rescue ArgumentError
    nil
  end

  def update_single_event
    return refuse_unreadable_start if unreadable_occurrence_start?
    return refuse_gone_occurrence if series_page_repeat?(event_params[:recurrence_rule])

    start_time, end_time = @event.times_after_update(@start_time, @end_time, keep: keep_dialog_times?)
    save_edit(start_time: start_time, end_time: end_time, space_id: event_params[:space_id],
              opened: opened_occurrence_start,
              **series_repeat(@event, event_params[:recurrence_rule].presence, start_time))
  end

  def update_series
    return refuse_unreadable_start if unreadable_occurrence_start?

    start_time, end_time = @event.times_after_update(@start_time, @end_time, keep: keep_dialog_times?, series: true)
    save_edit(start_time: start_time, end_time: end_time, opened: day_of_changed_times, all: true,
              **series_repeat(@event, event_params[:recurrence_rule], start_time))
  end

  # Excludes the occurrence the dialog was opened on from the series and creates it as its own event.
  def update_this_occurrence
    return refuse_unreadable_start if unreadable_occurrence_start?

    opened = opened_occurrence_start
    excluded, start_time, end_time = @event.occurrence_after_update(@start_time, @end_time, keep: keep_dialog_times?, opened: opened)
    return refuse_gone_occurrence unless excluded

    replacement = Event.new(**dialog_fields, space_id: event_params[:space_id], start_time: start_time, end_time: end_time,
                            recurrence_rule: nil, created_by_id: current_user.id)
    split_off(replacement, excluded, opened)
  end

  # The series and the replacement are written in one transaction (Event#split_occurrence!), so a refusal leaves the
  # series and its events as they were. Both are pushed to Google once it has committed.
  # A replacement that is not valid is not answered here: it raises, as it always has, and the request answers 422.
  def split_off(replacement, excluded, opened)
    replacement.validate!
    return unless save_or_refuse("failed_saves.event_update") do
      @event.split_occurrence!(excluded, replacement, staff_choice, by: current_user, opened: opened)
    end

    push_series_or_removal
    replacement.push_to_google_later
    dialog_done(notice: occurrence_saved_notice)
  end

  # A day changed alone becomes an entry of its own, a draft. Taken from a published series it is gone for everyone
  # else until it is published, which the answer says.
  def occurrence_saved_notice
    @event.draft ? "This event occurrence updated successfully." : t("admin_events.occurrence_now_draft")
  end

  # Copies one event (and its assignments) as a draft on the matching day of the target week, at the same wall
  # clock time in the app's time zone.
  def copy_event_as_draft(event, start_date, new_start_date)
    days_offset = (event.start_time.to_date - start_date.to_date).to_i
    day = new_start_date + days_offset.days
    new_start = day.change(hour: event.start_time.hour, min: event.start_time.min,
                           sec: event.start_time.sec, usec: event.start_time.usec)
    new_end = event.end_time.present? ? (new_start + (event.end_time - event.start_time)) : nil

    new_event = event.dup
    new_event.start_time = new_start
    new_event.end_time = new_end
    new_event.draft = true
    new_event.google_event_id = nil
    new_event.google_calendar_id = nil
    new_event.updated_by = nil
    new_event.save!
    # `users` leaves out deleted accounts, who cannot be planned any more
    new_event.assign_staff!(event.users.order("event_assignments.id").ids)
  end

  def shorten_event_series(notice, change)
    shorten_series(@event, change, failed: "failed_saves.event_update", updated_by: current_user) do
      push_series_or_removal
      dialog_done(notice: @event.destroyed? ? "Event series deleted." : notice)
    end
  rescue *UNDELETABLE
    dialog_done(alert: t("errors.admin.events.not_deleted"))
  end

  # What Google is told of a series after a cut: its new days, or the removal of its copy when none were left.
  def push_series_or_removal
    @event.destroyed? ? Event.remove_from_google_later(@event.google_copy) : @event.push_to_google_later
  end

  def remove_event(notice, opened: nil)
    return refuse_gone_occurrence unless @event.destroy_from_dialog!(opened: opened)

    Event.remove_from_google_later(@event.google_copy)
    dialog_done(notice: notice)
  rescue *UNDELETABLE
    dialog_done(alert: t("errors.admin.events.not_deleted"))
  end

  # The fields every save of the dialog writes; a blank title becomes the capitalized event type.
  def dialog_fields
    { title: event_params[:title].presence || event_params[:event_type].capitalize, description: event_params[:description],
      event_type: event_params[:event_type], training_id: event_params[:training_id], language: event_params[:language],
      course_name_id: event_params[:course_name] }
  end

  # Updates the event with the dialog's fields and `changes`, and its staff, then pushes it to Google. `opened` and
  # `all` as in Reschedulable#update_from_dialog!.
  def save_edit(opened: nil, all: false, **changes)
    attributes = { **dialog_fields, **changes, updated_by: current_user }
    return unless save_or_refuse("failed_saves.event_update") do
      @event.update_with_staff!(attributes, staff_choice, opened: opened, all: all)
    end

    push_stored_event
    dialog_done(notice: "Event updated successfully.")
  end

  # Tells Google of the event as it is stored once the save has committed: it may have been published or unpublished
  # since this copy was loaded.
  def push_stored_event
    Event.uncached { Event.find_by(id: @event.id) }&.push_to_google_later
  end

  def staff_ids = posted_ids(:staff_select)

  # The staff picked, and whom the dialog showed as assigned (nil from a page that does not send it).
  def staff_choice
    Event::StaffChoice.new(chosen: staff_ids, shown: (posted_ids(:shown_staff) if params.key?(:shown_staff)))
  end

  # The user ids a field of the dialog posted. A blank one only says that the field was there. What does not start
  # with a number becomes 0, nobody, whom a save refuses.
  def posted_ids(field) = Array.wrap(params[field]).compact_blank.map { |id| id.to_s.to_i }

  def event_params
    params.require(:event).permit(
      :title, :description, :utc_start_time, :utc_end_time, :recurrence_rule, :event_type, :space_id, :training_id, :language, :course_name
    )
  end
end

