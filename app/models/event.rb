class Event < ApplicationRecord
  include ScheduleValidations
  include Reschedulable
  # Where an event's Google copy is, read before the event is destroyed or unpublished.
  GoogleCopy = Data.define(:google_event_id, :calendar_id, :event_id)
  # The longest span a calendar feed answers in one request (the staff calendar and the shifts API).
  MAX_FEED_RANGE = 100.days
  # The colour of an assignee with no colour in the space, and of an event nobody is assigned to, in each calendar.
  UNASSIGNED_COLOR = "#bbb"
  MY_CALENDAR_UNASSIGNED_COLOR = "#3788d8"

  # The staff a dialog sends with a save: the user ids chosen in it, and those it showed as assigned when it opened.
  # A page opened before the dialog sent them gives nil for `shown` (kept for one release).
  class StaffChoice < Data.define(:chosen, :shown)
    # Who the save assigns: those chosen whom the dialog did not show as assigned. One it showed, and somebody else has
    # taken off since, stays off.
    def added = chosen - shown.to_a

    # Who the save takes off: those shown and no longer chosen. An earlier page listed only the space's present staff,
    # so nobody else can have been taken off on it.
    def taken_off(space_id) = (shown || StaffSpace.calendar_staff(space_id).ids) - chosen
  end

  # Whether a feed range is longer than the limit. An hour of slack lets a range counted in local days across a
  # clock change (an hour longer in seconds) through.
  def self.feed_range_too_long?(from, to)
    to - from > MAX_FEED_RANGE + 1.hour
  end

  # The event types stored for a space, alphabetical.
  def self.types_in(space_id) = where(space_id: space_id).distinct.order(:event_type).pluck(:event_type)

  # The rows of the events of other spaces in the window (a CalendarWindow) that somebody on this space's staff list is
  # assigned to: one for each of them and each occurrence. No view draws them as events; the admin calendar's staff view
  # shows who they keep, when and where.
  def self.rows_elsewhere(space_id, window)
    staff = StaffSpace.calendar_staff(space_id).ids
    theirs = EventAssignment.where(user_id: staff).select(:event_id)
    events = window.records(where.not(space_id: space_id).where(id: theirs)).includes(:space, :event_assignments)
    events.flat_map { |event| event.rows_elsewhere(window, staff) }
  end

  belongs_to :created_by, class_name: 'User'
  # Who last edited the event in the admin calendar; empty for an event nobody has edited since it was created.
  belongs_to :updated_by, class_name: 'User', optional: true
  belongs_to :space
  has_many :event_assignments, dependent: :destroy
  has_many :users, through: :event_assignments, source: :user

  belongs_to :training, optional: true
  belongs_to :course_name, optional: true

  # The types the admin calendar offers.
  TYPES = %w[shift training meeting other unavailability].freeze

  validates :start_time, :end_time, :event_type, presence: true
  validates :event_type, inclusion: { in: TYPES }, allow_blank: true
  
  # Only require a training if event_type is 'training' AND it's not a draft
  validates :training_id, presence: true, if: -> { event_type == 'training' && !draft? }

  validate :start_time_must_be_before_end_time
  validates :recurrence_rule, recurrence_rule: true, if: :check_recurrence_rule?
  validate :weekly_frequency_must_contain_days
  validate :repeat_must_have_a_day, if: :will_save_change_to_recurrence_rule?

  # The repeat rule is checked when it changes and when a draft is published (not when an event goes back to draft), so a
  # stored rule that is no longer valid cannot go live but does not block other edits.
  def check_recurrence_rule?
    will_save_change_to_recurrence_rule? || will_save_change_to_draft?(from: true, to: false)
  end

  # The space's drafts that start in the range: what publishing the shown range acts on.
  def self.drafts_in(space_id, range) = where(space_id: space_id, start_time: range, draft: true)

  # Those of them that deleting the range's drafts acts on: repeating ones are left alone.
  def self.deletable_drafts_in(space_id, range) = drafts_in(space_id, range).where(recurrence_rule: [nil, ""])

  # Publishes the space's drafts that start in the range, as `by`, all or none: when any draft cannot be
  # saved nothing is published. Returns the published events (none after a refusal) and the ones that could not be
  # saved, with their errors. The caller pushes each published event to Google (push_to_google_later) after the commit.
  def self.publish_drafts(space_id, range, by:)
    published = []
    failed = []
    # requires_new makes this a savepoint, so the rollback holds even when the caller is already in a transaction.
    transaction(requires_new: true) do
      # read with their row locks, so that one deleted, moved or published meanwhile is left out
      drafts_in(space_id, range).lock.find_each do |event|
        (event.publish(by: by) ? published : failed) << event
      end
      next if failed.empty?

      published.clear
      raise ActiveRecord::Rollback
    end
    [published, failed]
  end

  # Saves a new event and assigns its staff, all or none: a refused event or staff member raises
  # ActiveRecord::RecordInvalid (the record is on the error) and nothing is kept. The caller pushes the event to
  # Google (push_to_google_later) after this returns.
  def self.create_with_staff!(attributes, staff_ids)
    transaction do
      create!(attributes).tap { |event| event.assign_staff!(staff_ids) }
    end
  end

  # Destroys the space's non-recurring drafts that start in the range, all or none, and returns the Google copy of
  # each one (see destroy_for_google_removal!). A draft that cannot be destroyed raises and nothing is deleted.
  # The caller queues the removals with remove_from_google_later after this returns.
  def self.destroy_drafts!(space_id, range)
    transaction do
      # read with their row locks: one published or deleted meanwhile is left out, and a save of one waits here
      deletable_drafts_in(space_id, range).includes(:space).order(:id).lock.map(&:destroy_for_google_removal!)
    end
  end

  # Loads, in one query each for the list, the training and course of each event whose display_title names them.
  def self.preload_title_trainings(events)
    titled = events.select { |event| event.event_type == 'training' && event.titled_by_assignees? }
    ActiveRecord::Associations::Preloader.new(records: titled, associations: [:training, :course_name]).call
  end

  # Whether display_title names the assignees (and, for a training, the training) instead of the stored title: the
  # title is the type's own name and someone is assigned.
  def titled_by_assignees?
    title == event_type.capitalize && event_assignments.any?
  end

  # Single source of truth for event title formatting across the entire app
  def display_title(include_draft_indicator: true)
    prefix = draft && include_draft_indicator ? '✎ ' : ''
    "#{prefix}#{titled_by_assignees? ? assignees_title : title}"
  end

  # display_title without the assignees it may name, for a page that lists them on a line of their own.
  def title_alone
    titled_by_assignees? ? "#{'✎ ' if draft}#{assignees_title_subject}" : display_title
  end

  # The event as the admin calendar draws it in the window (a CalendarWindow): one row, or for a series one row for
  # each of its occurrences. staff_colors holds each staff member's colour in the space, by user id.
  def feed_rows(window, staff_colors)
    row = feed_row(staff_colors)
    recurrence_rule.blank? ? [row] : series_rows(window, row)
  end

  # Its rows for those of `staff` (user ids) who are assigned to it, as Event.rows_elsewhere gives them.
  def rows_elsewhere(window, staff)
    rows = time_rows(window, "elsewhere-#{id}")
    (event_assignments.map(&:user_id) & staff).flat_map do |user_id|
      rows.map { |row| elsewhere_row(row, user_id) }
    end
  end

  # One of time_rows as the row of one of those on it.
  def elsewhere_row(row, user_id)
    marks = row.fetch(:extendedProps).slice(:unreadableSeries)
    row.merge(id: "#{row.fetch(:id)}-#{user_id}",
              extendedProps: { elsewhere: { userId: user_id, space: space.name, draft: draft }, **marks })
  end
  private :elsewhere_row

  # The event's row with its own times: a one-off's, and what every row of a series starts from.
  def feed_row(staff_colors)
    { id: feed_id, title: display_title(include_draft_indicator: true),
      start: start_time.iso8601, end: end_time.iso8601,
      allDay: CalendarTime.all_day?(start_time, end_time),
      extendedProps: { name: event_type.capitalize, draft: draft, description: description, eventType: event_type,
                       titleAlone: title_alone, hours: hours_between(start_time, end_time),
                       trainingId: training_id, language: language, course_name: course_name,
                       assignedUsers: feed_assignees, background: feed_background(staff_colors) } }
  end

  # The id the admin calendar knows the event by.
  def feed_id = "event-#{id}"

  # Asks for the push of this event to Google Calendar and queues it, to be called once the change is committed.
  # The ask is recorded first (GoogleCalendar::PendingChange), so a push that could not be queued is queued again
  # later. Drafts are never
  # pushed. The Google event id is chosen here, before the first push, so that a retried push cannot create a
  # second copy. The job moves the Google copy first if the event now belongs to another calendar.
  def push_to_google_later
    return if draft

    assign_google_event_id
    GoogleCalendar::PendingChange.ask_push(id).enqueue
  end

  # Tells Google of this event as it is stored: the removal of its copy once destroyed, else a push. It is read again,
  # because it may have been published or unpublished since this copy was loaded. Call it after the commit.
  def sync_to_google_later
    if destroyed?
      self.class.remove_from_google_later(google_copy)
    else
      self.class.uncached { self.class.find_by(id: id) }&.push_to_google_later
    end
  end

  # The Google calendar that holds this event's Google copy: the recorded one, else the calendar of its space.
  def google_calendar
    google_calendar_id.presence || GoogleCalendar::EventPublisher.calendar_id_for(space)
  end

  # Makes the event a draft, under its row lock, so that a publish made since this copy was loaded is taken back
  # too. The Google ids are cleared because Google does not let a removed event's id be created again; a later publish
  # chooses a new one. Returns false when the event cannot be saved. The block is given where the Google copy is
  # (google_copy), read under the lock; once this has committed, the caller queues its removal with
  # Event.remove_from_google_later.
  def unpublish(by:)
    with_lock do
      yield google_copy if block_given?
      update(draft: true, updated_by: by, google_event_id: nil, google_calendar_id: nil)
    end
  end

  # Makes the event live, as `by`, under its row lock, so that what is checked is what is stored. Returns false when
  # the event cannot be saved. The caller pushes it to Google once this has committed (push_to_google_later).
  def publish(by:)
    with_lock { update(draft: false, updated_by: by) }
  end

  # Updates the event and its staff as a dialog left them, all or none: a refused change or staff member raises
  # ActiveRecord::RecordInvalid and the event and its staff stay as they were. `choice` is the dialog's StaffChoice:
  # only who was taken off loses their assignment, who stays keeps theirs and who is new gets one.
  # The event's row is held (update_from_dialog!), so two saves at once cannot assign somebody twice. `opened`,
  # `series` and a false answer are as there. The caller pushes the event to Google after this returns true.
  def update_with_staff!(attributes, choice, opened: nil, series: false)
    taken_off = choice.taken_off(space_id) # before the update, which may move the event to another space
    update_from_dialog!(attributes, opened: opened, series: series) do
      event_assignments.where(user_id: taken_off).destroy_all
      assign_staff!(choice.added)
    end
  end

  # Takes one occurrence out of this series: the rule gets `excluded`, the instant that occurrence starts, and a new
  # one-off `replacement` (a new, unsaved event) takes its place, all or none, with the staff the dialog left on it
  # (`choice`, as in update_with_staff!); the series keeps its own. A refused series, replacement or staff member
  # raises ActiveRecord::RecordInvalid and nothing is kept. The caller pushes both events to Google after this returns
  # true; a series that had no other day is destroyed by then. False, and nothing kept, when the occurrence the dialog
  # was opened on (`opened`) is gone.
  def split_occurrence!(excluded, replacement, choice, by:, opened: nil)
    with_lock do
      return false unless repeats_on?(opened)

      staying = assigned_ids - choice.taken_off(space_id)
      shorten_or_destroy!(rule_without(excluded), updated_by: by)
      replacement.save!
      replacement.carry_staff!(staying)
      replacement.assign_staff!(choice.added)
      true
    end
  end

  # Assigns each of these users who is not assigned yet. An id that is no user's raises ActiveRecord::RecordInvalid, so
  # call this inside the transaction of the write that owns it.
  def assign_staff!(user_ids)
    (user_ids.uniq - assigned_ids).each { |user_id| event_assignments.create!(user_id: user_id) }
  end

  # Destroys the event and returns its GoogleCopy, read before the row is gone, for the caller to pass to
  # remove_from_google_later once the surrounding transaction has committed.
  def destroy_for_google_removal!
    copy = google_copy
    destroy!
    copy
  end

  # Where the event's Google copy is: its Google id, the calendar that holds it and the event id.
  def google_copy
    GoogleCopy.new(google_event_id: google_event_id, calendar_id: google_calendar, event_id: id)
  end

  # Queues the removal of a destroyed event's copy in Google Calendar. Takes the GoogleCopy read from the event
  # before it was destroyed or unpublished; nothing is queued for an event that was never pushed.
  def self.remove_from_google_later(copy)
    return if copy.google_event_id.blank?

    GoogleCalendar::PendingChange.ask_removal(copy.event_id, copy.google_event_id, copy.calendar_id).enqueue
  end

  # The event as My Calendar colours it: the feed's stripes, but plain blue when nobody is assigned.
  def my_calendar_background(staff_colors)
    return MY_CALENDAR_UNASSIGNED_COLOR if event_assignments.empty?

    feed_background(staff_colors, fallback: MY_CALENDAR_UNASSIGNED_COLOR)
  end

  protected

  # Gives this new event people another event has, deleted accounts too, whom assign_staff! refuses. It does not look
  # at who is assigned already.
  def carry_staff!(user_ids)
    User.including_deleted.find(user_ids).each { |user| event_assignments.create!(user: user) }
  end

  private

  # Who is assigned as the database has it, in the order they were assigned. The column allows a row without a person.
  def assigned_ids = EventAssignment.where(event_id: id).order(:id).pluck(:user_id).compact

  # Equal stripes in each assignee's colour (fallback for a missing one); a draft is faded.
  def feed_background(staff_colors, fallback: UNASSIGNED_COLOR)
    colors = event_assignments.map { |assignment| staff_colors[assignment.user_id] || fallback }
    colors = [fallback] if colors.empty?
    width = 100.0 / colors.size
    stops = colors.map.with_index { |color, i| "#{color} #{width * i}%, #{color} #{width * (i + 1)}%" }
    "linear-gradient(to right, #{stops.join(', ')});#{' opacity: 0.8;' if draft}"
  end

  # "<subject> for <assignees>": the subject is the type, or for a training its name, course and language.
  def assignees_title
    "#{assignees_title_subject} for #{event_assignments.filter_map { |ea| ea.user&.name }.join(', ')}"
  end

  def assignees_title_subject
    return event_type.capitalize unless event_type == 'training'

    details = [course_name&.name, language].compact_blank.join(' - ')
    "#{training&.name || 'Training'}#{" (#{details})" if details.present?}"
  end

  # Each occurrence keeps the event's id (its start is not added to it), by which the dialog edits the event and
  # the drafts menu counts it once; what is the same on each (title, staff, colours) is `row`'s. A series whose rule
  # cannot be expanded is drawn once, at its own start.
  def series_rows(window, row)
    occurrences = RecurringSeries.for_record(self).occurrences_in(window)
    row = with_props(row, series: dialog_repeat)
    # an occurrence has its own length: it keeps the series' clock times, over a night the clocks change too
    occurrences.map do |occurrence|
      own = with_props(row, hours: hours_between(occurrence.starts_at, occurrence.ends_at))
      occurrence.feed_row(feed_id, own, id_per_start: false)
    end
  rescue *RecurringSeries::UNREADABLE_RULE => e
    Rails.error.report(e, context: { event_id: id }) # reported, not raised: the rest of the calendar still loads
    # one row at the series' own start, marked so the dialog can still delete the whole series
    [with_props(row, unreadableSeries: true)]
  end

  def with_props(row, **props) = row.merge(extendedProps: row.fetch(:extendedProps).merge(props))

  # When it runs in the window: its id, start, end and whether all day, once for each occurrence, each with an id of
  # its own. A series whose rule cannot be expanded runs once, at its own start, marked in whatever window.
  def time_rows(window, key)
    return [own_time_row(key)] if recurrence_rule.blank?

    occurrences = RecurringSeries.for_record(self).occurrences_in(window)
    occurrences.map { |occurrence| occurrence.feed_row(key, { extendedProps: {} }, id_per_start: true) }
  rescue *RecurringSeries::UNREADABLE_RULE => e
    Rails.error.report(e, context: { event_id: id })
    [with_props(own_time_row(key), unreadableSeries: true)]
  end

  # The row of time_rows with its own times.
  def own_time_row(key)
    { id: key, start: start_time.iso8601, end: end_time.iso8601,
      allDay: CalendarTime.all_day?(start_time, end_time), extendedProps: {} }
  end

  # The real length, which the staff hours add up: on a night the clocks change it is not what their faces say.
  def hours_between(from, to) = (to - from) / 1.hour

  def feed_assignees
    return [{ id: 0, name: "Unassigned" }] if event_assignments.empty?

    event_assignments.map { |assignment| { id: assignment.user&.id, name: assignment.user&.name } }
  end

  def assign_google_event_id
    return if google_event_id.present?

    Event.where(id: id, google_event_id: [nil, ""]).update_all(google_event_id: SecureRandom.hex(16))
    self.google_event_id = Event.where(id: id).pick(:google_event_id)
    clear_attribute_changes([:google_event_id])
  end
end
