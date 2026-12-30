class StaffNeededCalendar < ApplicationRecord
  belongs_to :space, optional: true

  COLOR_FORMAT = /\A#\h{6}\z/

  normalizes :color, with: ->(color) { color.strip.downcase }

  # Set for a link the space already held when its list is written again: it is not checked, so one stored before
  # the check does not stop the rest of the list from being saved.
  attr_accessor :link_already_stored

  validates :calendar_url, calendar_link: true, if: :will_save_change_to_calendar_url?, unless: :link_already_stored

  # The colour is written into style attributes by the calendar pages, so only a #rrggbb value is accepted. A
  # stored value is only checked when it changes, so an older row stays editable for its other fields.
  validates :color, format: { with: COLOR_FORMAT }, allow_blank: true, if: :will_save_change_to_color?

  scope :linked, -> { where.not(calendar_url: "") }
  # The calendars the opening-hours calendar of the home and hours pages shows.
  scope :open_hours, -> { where(role: "open_hours").linked.includes(:space).order(:id) }

  # Writes the space's list of calendars again from the rows given (their attributes), all or nothing: raises
  # ActiveRecord::RecordInvalid for the first row refused, and the list stays as it was. A link the space already
  # held, blanks around it aside, is not checked again. The space's row is held first, so two saves of its list run one
  # after the other; rows that only refer to the space (a sign-in) do not wait.
  def self.replace_for_space!(space_id, rows)
    transaction do
      Space.where(id: space_id).lock("FOR NO KEY UPDATE").load
      held = where(space_id: space_id).destroy_all.map { |calendar| calendar.calendar_url.strip }
      rows.each do |row|
        create!(row.merge(space_id: space_id, link_already_stored: held.include?(row.fetch(:calendar_url).to_s.strip)))
      end
    end
  end

  # The distinct links of these calendars.
  def self.links = linked.pluck(:calendar_url).uniq

  def display_name = name.presence || "Unnamed Calendar"

  # The name the opening-hours calendar shows: its space's, else its own.
  def hours_name = space&.name || display_name

  # The colour its rows and its filter are drawn in: its own, or one made from its link.
  def display_color = color.presence || ApplicationController.helpers.generate_color_from_id(calendar_url.to_s)

  # Its source for the public opening hours, with its occurrences in the window (a CalendarWindow) under its space's
  # name: the calendar's id, colour and rows. Nil when the server gave no body.
  def hours_feed_source(window)
    calendar = imported_calendar(hours_name)
    feed_source(calendar, window) if calendar.fetched?
  end

  # Its source for the admin calendar, with whether the calendar could not be read (`unreadable`). It is sent then too,
  # without rows, so that the page can name it.
  def admin_feed_source(window)
    calendar = imported_calendar(display_name)
    feed_source(calendar, window).merge(unreadable: calendar.failed?)
  end

  # The id the rows of this calendar carry (their groupId), as ImportedCalendar makes it from the link.
  def feed_id = Digest::MD5.hexdigest(calendar_url.to_s)

  validates :role, inclusion: { in: [nil, "", "open_hours"], allow_nil: true }
  validates :space_id, uniqueness: { scope: :role }, if: -> {
 role == "open_hours" }

  private

  def imported_calendar(name) = ImportedCalendar.load(calendar_url, name: name, color: display_color)

  def feed_source(calendar, window) = { id: calendar.id, color: calendar.color, events: calendar.feed_rows(window) }
end
