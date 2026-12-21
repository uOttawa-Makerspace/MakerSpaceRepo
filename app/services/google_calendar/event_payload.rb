# frozen_string_literal: true

module GoogleCalendar
  # Builds the Google Calendar event sent for an Event: title, description, times, time zone, attendees and the
  # recurrence lines. A series starts at its first occurrence.
  class EventPayload
    TIME_ZONE = "America/Toronto"
    LANGUAGES = { "en" => "English", "fr" => "French" }.freeze

    def initialize(event)
      @event = event
    end

    def build
      lines = recurrence_lines
      starts_at, ends_at = times(lines)
      gcal_event = Google::Apis::CalendarV3::Event.new(
        summary: @event.display_title(include_draft_indicator: false),
        description: description,
        start: event_time(starts_at),
        end: event_time(ends_at),
        attendees: attendees
      )
      gcal_event.recurrence = lines if lines.any?
      gcal_event
    end

    private

    # A series is sent from its first occurrence (RecurringSeries#first_occurrence), a one-off at its own times.
    def times(lines)
      first = lines.any? && RecurringSeries.for_record(@event).first_occurrence
      first ? [first.starts_at, first.ends_at] : [@event.start_time, @event.end_time]
    end

    def event_time(time)
      Google::Apis::CalendarV3::EventDateTime.new(date_time: time.iso8601, time_zone: TIME_ZONE)
    end

    def attendees
      return [] if Rails.env.test?

      @event.users.map { |user| Google::Apis::CalendarV3::EventAttendee.new(email: user.email) }
    end

    def description
      text = @event.description.to_s
      return text unless @event.event_type == "training" && @event.training_id.present?

      [text, training_details].reject(&:blank?).join("\n\n")
    end

    def training_details
      language = LANGUAGES.fetch(@event.language) { @event.language.to_s }
      [
        "Training: #{@event.training&.name_en || @event.training&.name}",
        "Language: #{language}",
        ("Course: #{@event.course_name.name}" if @event.course_name.present?)
      ].compact.join("\n")
    end

    def recurrence_lines
      return [] if @event.recurrence_rule.blank?

      @event.recurrence_rule.strip.lines.map(&:strip).select do |line|
        line.start_with?("RRULE:", "EXDATE:")
      end
    end
  end
end
