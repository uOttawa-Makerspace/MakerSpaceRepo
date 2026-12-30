# app/controllers/staff/unavailabilities_controller.rb
class Staff::UnavailabilitiesController < StaffAreaController
  include CalendarWindowed
  include CalendarDialog
  layout "staff_area"

  before_action :require_a_named_person, only: %i[create update]

  def index
    @external_unavailabilities = StaffExternalUnavailability.where(user_id: current_user.id)
  end

  def create
    start, finish = dialog_times
    @staff_unavailability = StaffUnavailability.new(
      **dialog_fields(default_title),
      start_time: start,
      end_time: finish,
      recurrence_rule: staff_params[:recurrence_rule].presence,
      user_id: target_user.id
    )

    return unless save_or_refuse("failed_saves.unavailability_create") { @staff_unavailability.save! }

    dialog_done(notice: "Unavailability created#{" for #{target_user.name}" if admin_managing_other_user?}.")
  end

  def update
    @staff_unavailability = StaffUnavailability.find(params[:id])
    authorize_unavailability!(@staff_unavailability)

    refusal = refusal_of_change
    return dialog_done(alert: refusal) if refusal

    case update_scope_of(@staff_unavailability)
    when "non-recurring" then update_single_unavailability
    when "all" then update_all_occurrences
    when "this" then update_this_occurrence
    when nil then refuse_gone_occurrence # posted by the dialog of an entry that did not repeat
    else dialog_done(alert: "Invalid update scope.")
    end
  end

  def destroy
    @staff_unavailability = StaffUnavailability.find(params[:id])
    authorize_unavailability!(@staff_unavailability)
    remove_unavailability("Unavailability deleted.")
  end

  def delete_with_scope
    @staff_unavailability = StaffUnavailability.find(params[:id])
    authorize_unavailability!(@staff_unavailability)
    if @staff_unavailability.recurrence_rule.blank?
      return removing_opened_day { |opened| remove_unavailability("Unavailability deleted.", opened: opened) }
    end

    case params[:scope]
    when "single"
      shorten_unavailability_series("This occurrence deleted.", :without_occurrence)
    when "following"
      shorten_unavailability_series("This and following deleted.", :ending_before)
    when "all" then remove_unavailability("All occurrences deleted.")
    else
      Rails.logger.error "Invalid scope received: #{params[:scope]}"
      dialog_done(alert: "Invalid delete scope: #{params[:scope]}")
    end
  end

  # The occurrences in the window (CalendarWindow, required) of the staff member's own unavailabilities and of
  # those of their linked calendars.
  def json
    window = CalendarWindow.bounded(params)
    name = StaffExternalUnavailability.display_name_for(current_user.name)
    calendars = current_user.staff_external_unavailabilities.map { |external| [external, external.fetch_calendar(name:)] }
    report_failed_calendars(calendars)

    render json: own_unavailability_rows(window) + calendars.flat_map { |external, calendar|
      # only the host is ever sent: a private link holds its secret in the path
      calendar.feed_rows(window, prefix: "External - ", props: { sourceHost: external.source_host })
    }
  end

  def update_external_unavailabilities
    calendars = Array(params[:external_calendar]).compact_blank.map(&:to_s)
    records = calendars.map { |url| StaffExternalUnavailability.new(user_id: current_user.id, ics_url: url) }

    # Nothing is replaced unless every link is usable.
    if (invalid = records.find(&:invalid?))
      return redirect_back_to_the_week_shown(
        alert: "#{invalid.ics_url.truncate(80)} is not an http or https link. Nothing was changed."
      )
    end

    StaffExternalUnavailability.transaction do
      StaffExternalUnavailability.where(user_id: current_user.id).destroy_all
      records.each(&:save!)
    end
    ImportedCalendar.forget_failures(calendars)
    ImportedCalendarRefreshJob.perform_later(user_id: current_user.id)

    redirect_back_to_the_week_shown(notice: "External calendar links updated.")
  end

  private

  # To the page the form was sent from, whose address holds the week or month it showed. Only a page of this site:
  # a redirect to another host is off unless asked for.
  def redirect_back_to_the_week_shown(flashes)
    redirect_back_or_to staff_unavailabilities_path, **flashes
  end

  def own_unavailability_rows(window)
    window.records(StaffUnavailability.where(user_id: current_user.id)).flat_map do |unavailability|
      unavailability.feed_rows(window, title: unavailability.title || "Unavailable", extendedProps: { description: unavailability.description })
    end
  end

  # The hosts of the linked calendars that could not be loaded go in a header, a JSON list (null for a link whose
  # host cannot be read). The header is not part of the body's ETag, so a browser must not reuse an earlier answer.
  def report_failed_calendars(calendars)
    failed_hosts = calendars.select { |_external, calendar| calendar.failed? }.map { |external, _calendar| external.source_host }
    response.set_header("Cache-Control", "no-store")
    response.set_header("X-Failed-Calendars", failed_hosts.to_json) unless failed_hosts.empty?
  end

  def staff_params
    params.require(:staff_unavailability).permit(
      :user_id, :title, :description, :utc_start_time, :utc_end_time, :recurrence_rule, :event_type
    )
  end

  # The admin calendar's form names the person in `user_id`, empty when nobody was chosen: refused. A staff member's
  # own page sends none.
  def require_a_named_person
    return unless current_user.admin? && params.key?(:staff_unavailability) && staff_params[:user_id] == ""

    dialog_done(alert: t("admin_events.person_required"))
  end

  # Why the posted form cannot be saved over the entry, whose type and person stay what they are; nil when it can.
  def refusal_of_change
    type = staff_params[:event_type]
    return "Cannot change an unavailability to another event type." if type.present? && type != "unavailability"

    person = staff_params[:user_id]
    t("calendar_dialog.person_locked") if person.present? && person.to_i != @staff_unavailability.user_id
  end

  # Returns the user whose unavailability is being managed
  def target_user
    @target_user ||= if admin_managing_other_user?
      # Use the safe navigation operator or fallback to params
      user_id = @staff_unavailability&.user_id || staff_params[:user_id]
      User.find(user_id)
    else
      current_user
    end
  end

  # Can the current user manage another user's unavailabilities?
  def admin_managing_other_user?
    return false unless current_user.admin?

    # If we are working on an existing record (Edit, Update, Delete)
    if @staff_unavailability.present?
      return @staff_unavailability.user_id != current_user.id
    end
    
    # If we are creating a new record (Create), check raw params safely
    # We access params directly here to avoid the 'param is missing' error from strong params
    if params[:staff_unavailability].present? && params[:staff_unavailability][:user_id].present?
      return params[:staff_unavailability][:user_id].to_i != current_user.id
    end

    false
  end

  # Ensure user can only edit their own unavailabilities (unless admin)
  def authorize_unavailability!(unavailability)
    return if current_user.admin?
    return if unavailability.user_id == current_user.id

    raise ActiveRecord::RecordNotFound.new(nil, "StaffUnavailability")
  end

  # The title (a blank one becomes `default`) and the description, which is kept as plain text.
  def dialog_fields(default = "Unavailable")
    { title: staff_params[:title].presence || default, description: ActionController::Base.helpers.strip_tags(staff_params[:description].to_s) }
  end

  def default_title
    admin_managing_other_user? ? "Unavailable (Admin)" : "Unavailable"
  end

  def after_dialog_path
    # If the user was on an admin page (like the Admin Calendar), send them back there.
    # This handles the case where an Admin edits their OWN unavailability from the Admin Calendar.
    if current_user.admin? && request.referer.to_s.match?(/admin/)
      return admin_calendar_index_path
    end

    # If explicitly managing another user (and referer check failed for some reason)
    if admin_managing_other_user?
      admin_calendar_index_path
    else
      # Default for standard staff usage
      staff_unavailabilities_path
    end
  end

  def update_single_unavailability
    return refuse_unreadable_start if unreadable_occurrence_start?
    return refuse_gone_occurrence if series_page_repeat?(staff_params[:recurrence_rule])

    start, finish = @staff_unavailability.times_after_update(*dialog_times, keep: keep_dialog_times?)
    save_unavailability("Unavailability updated successfully.", start_time: start, end_time: finish,
                        opened: opened_occurrence_start,
                        **series_repeat(@staff_unavailability, staff_params[:recurrence_rule].presence, start))
  end

  def update_all_occurrences
    return alert_unreadable_times if unreadable_times?
    return refuse_unreadable_start if unreadable_occurrence_start?

    start, finish = @staff_unavailability.times_after_update(*dialog_times, keep: keep_dialog_times?, series: true)
    save_unavailability("All occurrences updated successfully.", start_time: start, end_time: finish,
                        opened: day_of_changed_times, all: true,
                        **series_repeat(@staff_unavailability, staff_params[:recurrence_rule], start))
  end

  # Updates the entry with the dialog's fields and `changes`. `opened` and `all` as in
  # Reschedulable#update_from_dialog!.
  def save_unavailability(notice, opened: nil, all: false, **changes)
    return unless save_or_refuse("failed_saves.unavailability_update") do
      @staff_unavailability.update_from_dialog!({ **dialog_fields, **changes }, opened: opened, all: all)
    end

    dialog_done(notice: notice)
  end

  def update_this_occurrence
    return alert_unreadable_times if unreadable_times?
    return refuse_unreadable_start if unreadable_occurrence_start?

    return unless save_or_refuse("failed_saves.unavailability_update") { split_opened_occurrence }

    dialog_done(notice: "This occurrence updated successfully.")
  end

  # Replaces the occurrence the dialog was opened on with a one-off of what it posts; false when the series has no such
  # occurrence.
  def split_opened_occurrence
    opened = opened_occurrence_start
    excluded, start, finish =
      @staff_unavailability.occurrence_after_update(*dialog_times, keep: keep_dialog_times?, opened: opened)
    one_off = { **dialog_fields, start_time: start, end_time: finish }
    @staff_unavailability.split_out_occurrence!(excluded, opened: opened, **one_off)
  end

  def remove_unavailability(notice, opened: nil)
    return refuse_gone_occurrence unless @staff_unavailability.destroy_from_dialog!(opened: opened)

    dialog_done(notice: notice)
  end

  def shorten_unavailability_series(notice, change)
    shorten_series(@staff_unavailability, change, failed: "failed_saves.unavailability_update") do
      dialog_done(notice: @staff_unavailability.destroyed? ? "All occurrences deleted." : notice)
    end
  end

  # The posted start and end as UTC times; nil for one that is missing or not a time.
  def dialog_times
    [parse_time(staff_params[:utc_start_time]), parse_time(staff_params[:utc_end_time])]
  end

  def unreadable_times?
    dialog_times.any?(&:nil?)
  end

  # The model's blank-time messages for a series edit that has no usable start or end.
  def alert_unreadable_times
    record = StaffUnavailability.new
    start, finish = dialog_times
    record.errors.add(:start_time, :blank) if start.nil?
    record.errors.add(:end_time, :blank) if finish.nil?
    dialog_done(alert: validation_message(record, "failed_saves.unavailability_update"))
  end
end