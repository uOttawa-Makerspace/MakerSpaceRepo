class SubSpaceBooking < ApplicationRecord
  include Ownable
  include DisplayUser
  include ApprovableByOthers

  belongs_to :user, optional: true
  display_user_for :user
  belongs_to :approved_by, class_name: "User", optional: true
  belongs_to :sub_space
  belongs_to :recurring_booking, optional: true
  # The state of a booking is stored twice while older code may still run: `status`, and booking_status_id
  # (the matching booking_statuses row, which older rows and the audit tables reference). Every writer goes
  # through booking_status=, which sets both. Lists and the calendar feed read `status`; every decision
  # (the predicates and scopes below) reads current_status. A new booking must be saved with both (see
  # save_with_status!). Optional on the association because the id may still be empty on rows older than
  # the status id column. The enum allows nil only so valid_without_status? can check a new booking before
  # its status is chosen; the column is NOT NULL.
  belongs_to :booking_status, optional: true
  validates :booking_status, :status, presence: true, on: :create
  enum :status, { pending: "pending", approved: "approved", declined: "declined" },
       validate: { allow_nil: true }, instance_methods: false, scopes: false
  # The old status row, kept only for deleting a booking. The booking still points at the row, so
  # `dependent: :destroy` refuses a plain destroy; the Google sync deletes the booking without callbacks
  # and relies on the ON DELETE CASCADE to remove the row. Nothing writes the row any more, so a booking
  # made since has none; the state of a booking is status.
  has_one :sub_space_booking_status,
          dependent: :destroy
  validates :name, presence: true
  validates :description, presence: true
  validates :start_time, presence: true
  validates :end_time, presence: true
  validate :end_time_after_start_time
  validate :times_not_in_past

  # the Google Calendar sync mirrors events that already exist in Google,
  # past ones included (a full sync lists every event). Only that mirror sets
  # this; a booking made in the app may never start in the past.
  attr_accessor :allow_past_start

  # the instant "now" means for this record's past-date check. The
  # booking controller sets it once per request, so a whole recurring series is
  # judged against one clock read; otherwise it is read at validation.
  attr_writer :reference_time

  def reference_time
    @reference_time || Time.current
  end

  # the one past-date rule, for every role (admins and admin blocks
  # included). A booking may not start before now; the current minute counts
  # as now, since the booking form picks whole minutes.
  def self.start_in_past?(start_time, now = Time.current)
    start_time.present? && start_time < now.beginning_of_minute
  end

  # The full past-start error, for a response that has no record to carry it
  # (a recurring series whose occurrences are all in the past).
  def self.past_start_message
    message = I18n.t(:"activerecord.errors.models.sub_space_booking.attributes.start_time.in_the_past")
    I18n.t(:"errors.format", default: "%{attribute} %{message}",
                             attribute: human_attribute_name(:start_time), message: message)
  end

  # the one overlap rule. Exact half-open intersection of [start, end):
  # back-to-back bookings do not overlap, any positive overlap does. Every
  # conflict check goes through here so the paths cannot diverge.
  scope :overlapping,
        lambda { |start_time, end_time|
          where("(sub_space_bookings.start_time, sub_space_bookings.end_time) OVERLAPS (?, ?)",
                start_time, end_time)
        }

  # The status of a booking while it is stored twice: `status`, and the status of its booking_statuses row
  # (`row_status`; nil without a row, or for a row that is none of the three). Code from before the status
  # column (an old container during a deploy, or an image put back after a rollback) writes only the row, so
  # the two can disagree. The rule, read by every page, the feed and every decision:
  # - when they agree, or one is missing, that status;
  # - a decision wins over pending (approved or declined in either column beats pending in the other), so
  #   nothing moves a decided booking back to pending;
  # - approved against declined is a conflict: the row's status is read (the older code that wrote it is the
  #   only writer that can make them differ), and `bookings:status_check` lists it for a person to settle.
  def self.current_status(status, row_status)
    [row_status, status].find { |value| value && value != "pending" } || row_status || status
  end

  # The same rule in SQL, for the lists, the feed and the claiming updates. A row is "undecided" when the
  # booking has none, or it is pending or none of the three.
  scope :row_in, ->(*statuses) { where(booking_status_id: BookingStatus.ids_for(*statuses)) }
  scope :row_undecided, lambda {
    where(booking_status_id: nil).or(where.not(booking_status_id: BookingStatus.ids_for("approved", "declined")))
  }
  scope :pending, -> { where(status: "pending").and(row_undecided) }
  scope :approved, -> { row_in("approved").or(where(status: "approved").and(row_undecided)) }
  scope :declined, -> { row_in("declined").or(where(status: "declined").and(row_undecided)) }
  # Bookings that have not ended yet (running or still to come).
  scope :not_ended, -> { where(arel_table[:end_time].gt(Time.current)) }

  # Reads the booking_status association: lists that call it for many bookings preload it.
  def current_status = self.class.current_status(status, booking_status&.status)

  def pending? = current_status == "pending"
  def approved? = current_status == "approved"
  def declined? = current_status == "declined"

  # Sets the booking_statuses row and the status it stands for together (nil clears both): the one place a
  # status is written. The writers below that skip validations copy both attributes from here.
  def booking_status=(booking_status)
    super
    self.status = booking_status&.status
  end

  # Saves a booking the user is making: gives it its first state (apply_initial_state), puts it in the series
  # when one is given, and saves it with its status. Returns nil when saved, or the Refusal of the record's own
  # checks (nothing is saved then). Mail is the caller's, after the save is committed.
  def save_booked_by(user, recurring_booking: nil)
    apply_initial_state(by: user)
    self.recurring_booking = recurring_booking # saved with the booking itself
    save!
    nil
  rescue ActiveRecord::RecordInvalid => e
    Refusal.invalid(e.record)
  end

  # Saves a new booking with its first status (a booking_statuses row).
  def save_with_status!(booking_status)
    self.booking_status = booking_status
    save!
  end

  # Changes the status of a saved booking without running validations (a booking that no longer passes
  # some rule can still be approved or declined). Like the two methods below, it sets updated_at.
  def change_status!(booking_status)
    self.booking_status = booking_status
    update_columns(**status_attributes, updated_at: Time.current)
  end

  # Approves the booking if it is still pending and says whether this call did it, so only one of two
  # simultaneous approvals goes on to mail the owner. It writes only the status and approval columns
  # (no validations), so a past pending booking can still be approved.
  def approve_if_pending!(by:)
    claim_pending(BookingStatus.approved, **approval_stamp(by))
  end

  # Declines the booking if it is still pending and says whether this call did it, so only one of two
  # simultaneous declines goes on to mail the owner. It also clears any earlier approval stamp, and
  # writes without validations like approve_if_pending!.
  def decline_if_pending!
    claim_pending(BookingStatus.declined, approved_at: nil, approved_by_id: nil)
  end

  # Moves a booking that is still pending (as decisions read it) to the status in one update, with the other
  # columns given, and says whether this call did it. A booking another request changed first is left as
  # stored, and so is this record.
  def claim_pending(booking_status, **columns)
    self.booking_status = booking_status
    claimed = self.class.pending.where(id: id).update_all(**status_attributes, **columns, updated_at: Time.current)
    if claimed.zero?
      restore_attributes(%i[status booking_status_id])
      return false
    end

    reload
    true
  end

  def status_attributes = { status: status, booking_status_id: booking_status_id }
  private :claim_pending, :status_attributes

  # Gives every booking of the list the status, each through change_status!.
  def self.change_status_of!(bookings, booking_status)
    transaction { bookings.each { |booking| booking.change_status!(booking_status) } }
  end

  # Checks everything except the status, for a new booking whose status is chosen after the checks.
  def valid_without_status?
    valid?(:without_status)
  end

  # Destroys the booking together with its status, the one way a booking is
  # removed. The booking and its status row reference each other, so both links
  # are cleared before either row goes; a booking without a status is simply
  # destroyed. All or nothing.
  def destroy_with_status!
    transaction do
      status = sub_space_booking_status
      status&.update_column(:sub_space_booking_id, nil)
      update_column(:sub_space_booking_status_id, nil)
      # Deleted, not destroyed: the status row's only callback refuses to go while a booking points at it,
      # and the link was cleared above. Destroying it would load the row's bookings once per booking.
      status&.delete
      destroy!
    end
  end

  # FIXME: THIS DOESNT REALLY WORK FOR ICS TO MAKERROOM AND BREAKS THE GCAL INTEGRATION
  # before_save :upsert_google_booking,
  #   if: ->(sub_space_booking) {[10, 11].include?(sub_space_booking.sub_space_id)}
  
  # before_destroy :delete_google_booking

  def upsert_google_booking
    SubSpaceBooking.upsert_booking(self)
  end

  def delete_google_booking
    SubSpaceBooking.delete_booking(self) if google_booking_id.present?
  end

  def self.authorizer = GoogleCalendar::ServiceAccount.authorizer

  # The calendar colours, by id; the page names each from sub_space_booking.legend.<id>.
  COLOR_LEGEND = [
    { id: "your_pending_bookings", color: "#B5A500" },
    { id: "your_confirmed_bookings", color: "#49794b" },
    { id: "other_pending_bookings", color: "#FFA500" },
    { id: "other_confirmed_bookings", color: "#497979" },
    { id: "blocking_booking", color: "#ABABABFF" }
  ]

  # The past-date rule applies only while the times are being set. It
  # compares at minute precision, like the form: resubmitting "09:00" for a
  # stored 09:00:30 (a Google-mirrored row) is not a move.
  # - A new booking, or an edit that moves the start: the start may not be in
  #   the past.
  # - A booking in progress (start <= now < its stored end) may move only its
  #   end, to an end after now (extending or shortening it).
  # - A booking that has already ended (stored end <= now) may not have its
  #   times changed at all.
  # A booking that has not started may move its end freely. "Now" is the
  # current minute for every comparison. Saves that leave the times alone
  # (status changes, approvals, renames) keep working on bookings that are now
  # past.
  def times_not_in_past
    return if allow_past_start

    now = reference_time.beginning_of_minute
    if new_record?
      start_not_in_past(now)
    elsif times_changing?
      moved_times_not_in_past(now)
    end
  end

  # An edit that moves the times: an ended booking may not move, a moved start may not be in the past, and a
  # booking in progress may not end in the past.
  def moved_times_not_in_past(now)
    if stored_end_passed?(now)
      errors.add(:end_time, :booking_ended)
    elsif minute_changed?(:start_time)
      start_not_in_past(now)
    elsif in_progress_ending_in_past?(now)
      errors.add(:end_time, :in_the_past)
    end
  end

  def start_not_in_past(now)
    errors.add(:start_time, :in_the_past) if self.class.start_in_past?(start_time, now)
  end

  def stored_end_passed?(now)
    stored_end = attribute_in_database(:end_time)
    stored_end.present? && stored_end <= now
  end

  def in_progress_ending_in_past?(now)
    self.class.start_in_past?(start_time, now) && end_time.present? && end_time <= now
  end
  private :moved_times_not_in_past, :start_not_in_past, :stored_end_passed?, :in_progress_ending_in_past?

  # Whether this save moves the booking, at minute precision (the form picks
  # whole minutes, so "09:00" resubmitted for a stored 09:00:30 is no move).
  # The past-date rule and the controller's duration/week limits share it.
  def times_changing?
    minute_changed?(:start_time) || minute_changed?(:end_time)
  end

  # Whether this save moves the booking in time or to another room.
  def moving?
    times_changing? || will_save_change_to_sub_space_id?
  end

  # Whether this save changes what the booker was told about the booking: its times, its room, its title or its
  # description (the booker is mailed the new details). Whether it blocks the room is not the booker's concern.
  def details_changing?
    moving? || will_save_change_to_name? || will_save_change_to_description?
  end

  # Whether an admin block in this booking's room, other than this booking, overlaps its times (the zoned
  # instants the model stores, compared with the stored UTC instants of the blocks).
  def overlaps_block?
    return false unless times_present?

    SubSpaceBooking
      .where(sub_space_id: sub_space_id)
      .where(blocking: true)
      .where.not(id: id)
      .overlapping(start_time.utc, end_time.utc)
      .any?
  end

  # The booking's length in hours, or nil while a time is missing (every limit check below reads it, so a
  # booking with a missing time breaks no limit).
  def duration_hours
    (end_time - start_time) / 1.hour if times_present?
  end

  # Hours the booking's owner already has in the booking's sub space, in the week (Time.zone) containing
  # the booking's start_time, not counting the booking itself.
  def owner_hours_that_week
    week = start_time.in_time_zone.all_week
    SubSpaceBooking
      .where(sub_space_id: sub_space_id, user_id: user_id)
      .where.not(id: id)
      .where(start_time: week)
      .sum { |other| other.end_time - other.start_time } / 1.hour
  end

  # Whether the booking is longer than its room's maximum duration. False when the room has no maximum or a
  # time is missing.
  def exceeds_maximum_duration?
    max_duration = sub_space.maximum_booking_duration
    hours = duration_hours
    !max_duration.nil? && !hours.nil? && hours > max_duration
  end

  # Whether the booking takes its owner past the room's maximum hours that week, counting the owner's other
  # bookings in the room. False when the room has no weekly maximum or a time is missing.
  def exceeds_weekly_hours?
    max_per_week = sub_space.maximum_booking_hours_per_week
    hours = duration_hours
    !max_per_week.nil? && !hours.nil? && owner_hours_that_week + hours > max_per_week
  end

  # Sets what a new booking starts with when the user books it: its first status (see initial_status), the
  # room's default visibility and, when an admin books it, the approval stamp (an admin booking is always
  # approved). Sets only the booking's own attributes; the caller saves it.
  def apply_initial_state(by:)
    admin = by.admin?
    self.booking_status = initial_status(booked_by_admin: admin)
    self.public = sub_space.default_public
    assign_attributes(approval_stamp(by)) if admin
  end

  # The status a new booking starts with: approved when an admin books it or its room needs no approval;
  # otherwise approved only up to the room's automatic-approval hours, and pending beyond them, when the
  # room has none or while a time is missing.
  def initial_status(booked_by_admin:)
    return BookingStatus.approved if booked_by_admin || !sub_space.approval_required

    auto_hours = sub_space.max_automatic_approval_hour
    hours = duration_hours
    [auto_hours, hours].none?(nil) && hours <= auto_hours ? BookingStatus.approved : BookingStatus.pending
  end

  def times_present?
    [start_time, end_time].none?(nil)
  end

  # Who approved the booking, and when: written by approve_if_pending! and by apply_initial_state.
  def approval_stamp(by)
    { approved_at: Time.current, approved_by_id: by.id }
  end
  private :times_present?, :approval_stamp

  def minute_changed?(attribute)
    to_minute = ->(time) { time&.change(sec: 0) }
    to_minute.call(attribute_in_database(attribute)) != to_minute.call(public_send(attribute))
  end

  def end_time_after_start_time
    return unless start_time.present? && end_time.present? && start_time >= end_time

    errors.add(:end_time, :before_start)
  end

  # Whether the user may see the booking's name and description: everyone for a public booking, admins for
  # any booking, and the owner for their own booking unless it blocks the room.
  def details_visible_to?(user)
    public || user.admin? || (!blocking && owned_by?(user))
  end

  # Whether the user may delete or change the booking: its owner or an admin.
  def managed_by?(user)
    owned_or_administered_by?(user)
  end

  # Whether the user may open the edit form. A pending booking: its owner or an admin. An approved booking: an
  # admin. A booking in any other status: anyone.
  def editable_by?(user)
    return owned_or_administered_by?(user) if pending?
    return user.admin? if approved?

    true
  end

  def self.color_legend
    COLOR_LEGEND
  end

  def color(current_user_id)
    status =
      if blocking
        "blocking_booking"
      elsif approved?
        if user_id == current_user_id
          "your_confirmed_bookings"
        else
          "other_confirmed_bookings"
        end
      elsif user_id == current_user_id
        "your_pending_bookings"
        else
          "other_pending_bookings"
      end
    COLOR_LEGEND.find { |c| c[:id] == status }[:color]
  end

  ##
  # Posts a sub space booking into google cal (or updates an existing one)
  def self.upsert_booking(sub_space_booking)
    service = Google::Apis::CalendarV3::CalendarService.new
    service.authorization = authorizer
    attendees = []
    attendees << Google::Apis::CalendarV3::EventAttendee.new(
          email: sub_space_booking.user.email)

    title = sub_space_booking.name

    description = sub_space_booking.description.to_s

    gcal_event = 
      Google::Apis::CalendarV3::Event.new(
        summary: title,
        description: description,
        start:
          Google::Apis::CalendarV3::EventDateTime.new(
            date_time: sub_space_booking.start_time.iso8601,
            time_zone: "America/Toronto"
          ),
        end:
          Google::Apis::CalendarV3::EventDateTime.new(
            date_time: sub_space_booking.end_time.iso8601,
            time_zone: "America/Toronto"
          ),
          attendees: attendees
      )

    calendar_id = GoogleCalendar::EventPublisher::SHARED_CALENDAR
    if sub_space_booking.google_booking_id.present?
      begin # Update an existing booking
        service.update_event(calendar_id, sub_space_booking.google_booking_id, gcal_event)
      rescue Google::Apis::ClientError => e
        HandledError.report(e, source: "sub_space_booking.upsert_booking", step: "update", sub_space_booking_id: sub_space_booking.id)
      end
    else
      begin #Create a new booking
        Rails.logger.debug "CREATE GOOGLE CAL BOOKING"
        response = service.insert_event(calendar_id, gcal_event)
        sub_space_booking.update(google_booking_id: response.id)
      rescue StandardError => e
        HandledError.report(e, source: "sub_space_booking.upsert_booking", step: "create", sub_space_booking_id: sub_space_booking.id)
      end
    end
  end

  ##
  # Deletes a google event if the sub space booking had one in google cal.
  def self.delete_booking(sub_space_booking)
    service = Google::Apis::CalendarV3::CalendarService.new
    service.authorization = authorizer
    
    calendar_id = GoogleCalendar::EventPublisher::SHARED_CALENDAR

    begin
      service.delete_event(calendar_id, sub_space_booking.google_booking_id)
    rescue Google::Apis::ClientError => e
      # Expected outcome, not a failure: Google no longer has the event, so nothing is left to delete.
      return if [404, 410].include?(e.status_code)

      HandledError.report(e, source: "sub_space_booking.delete_booking", sub_space_booking_id: sub_space_booking.id)
    end
  end
end
