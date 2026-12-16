# frozen_string_literal: true

module Api
  module V1
    # Published shift events of a space inside a window, shaped for FullCalendar:
    # [{id, title, start, end, allDay, extendedProps{eventType, description, background}}].
    # Same rules as the legacy staff/my_calendar#json: a one-off event must lie
    # fully inside the window; a recurring event is expanded to its occurrences
    # that start in the window. Unlike the legacy, assignees and their colours
    # are preloaded (no per-event queries), and only the fields the app reads are
    # sent (no name/draft/hasCurrentUser). Assignee names appear in `title`, as
    # in the legacy; no email or other user column is sent.
    module ShiftEventSerializer
      DEFAULT_COLOR = "#3788d8"
      # A recurrence rule is admin-entered (FREQ=MINUTELY gives
      # 144k occurrences in 100 days), so the work is bounded: occurrences are
      # enumerated lazily and enumeration stops at these caps.
      MAX_OCCURRENCES_PER_EVENT = 500
      MAX_ITEMS = 2000

      Result = Struct.new(:items, :truncated)

      module_function

      def call(**)
        result(**).items
      end

      # Same as `call`, but also says whether a cap cut the response short.
      def result(space:, from:, to:, user_id: nil)
        colors = StaffSpace.where(space_id: space.id).pluck(:user_id, :color).to_h
        shown, truncated = pick_occurrences(listed_events(space, from, to, user_id), from, to)
        # Assignees are read only for the events that are listed: a series with no occurrence in the window
        # or an event past the item cap is never shown, so its assignments are not loaded.
        ActiveRecord::Associations::Preloader.new(records: shown.map(&:event).uniq,
                                                  associations: { event_assignments: :user }).call
        Result.new(shown.map { |occurrence| format(occurrence, colors) }, truncated)
      end

      Occurrence = Struct.new(:event, :id, :start_time, :end_time) do
        def self.whole(event) = new(event, "event-#{event.id}", event.start_time, event.end_time)
      end

      def listed_events(space, from, to, user_id)
        events = Event.where(space_id: space.id, draft: false, event_type: "shift")
                      .where("((events.recurrence_rule IS NULL OR events.recurrence_rule = '') AND events.start_time >= :from AND events.end_time <= :to) " \
                             "OR (events.recurrence_rule <> '' AND events.start_time < :to)", from: from, to: to)
        events = events.where(id: EventAssignment.where(user_id: user_id).select(:event_id)) if user_id
        events.order(:start_time, :id)
      end

      # The occurrences to list, in order, and whether a cap cut them short. Nothing here reads assignments.
      def pick_occurrences(events, from, to)
        shown = []
        truncated = false
        events.each do |event|
          return [shown, true] if shown.size >= MAX_ITEMS

          if event.recurrence_rule.present?
            found = expand(event, from, to, [MAX_ITEMS - shown.size, MAX_OCCURRENCES_PER_EVENT].min)
            truncated = found.truncated || truncated
            shown.concat(found.items)
          else
            shown << Occurrence.whole(event)
          end
        end
        [shown, truncated]
      end

      def expand(event, from, to, limit = MAX_OCCURRENCES_PER_EVENT)
        found = RecurringSeries.for_record(event).occurrences_starting_in(from..to, limit: limit)
        occurrences = found.occurrences.map do |occ|
          Occurrence.new(event, "event-#{event.id}-#{occ.starts_at.to_i}", occ.starts_at, occ.ends_at)
        end
        Result.new(occurrences, found.truncated)
      rescue *RecurringSeries::UNREADABLE_RULE => e
        # A stored rule that cannot be expanded: report it, with the event id only, then show
        # the event once if it is inside the window (legacy behaviour). Any other error is a bug and raises.
        Rails.error.report(e, handled: true, context: { event_id: event.id })
        Result.new(inside?(event, from, to) ? [Occurrence.whole(event)] : [], false)
      end

      def inside?(event, from, to) = event.start_time >= from && event.end_time <= to

      def format(occurrence, colors)
        event = occurrence.event
        start_time = occurrence.start_time
        end_time = occurrence.end_time
        assignments = event.event_assignments.select(&:user)
        {
          id: occurrence.id,
          title: event.display_title,
          start: start_time.iso8601,
          end: end_time.iso8601,
          allDay: CalendarTime.all_day?(start_time, end_time),
          extendedProps: {
            eventType: event.event_type,
            description: event.description,
            background: background(assignments, colors)
          }
        }
      end

      def background(assignments, colors)
        return DEFAULT_COLOR if assignments.empty?

        n = assignments.size
        stops = assignments.each_with_index.map do |ea, i|
          c = colors[ea.user_id].presence || DEFAULT_COLOR
          "#{c} #{(100.0 / n) * i}%, #{c} #{(100.0 / n) * (i + 1)}%"
        end
        "linear-gradient(to right, #{stops.join(', ')});"
      end
    end
  end
end
