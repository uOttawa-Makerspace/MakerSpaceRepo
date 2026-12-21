# frozen_string_literal: true

# An upcoming workshop on the homepage, read from one event of the simpli.events organizer feed: its name, its start
# (the feed's startTime, milliseconds since the epoch), and its link and picture as the feed wrote them (the view shows
# those only through http_url and css_url). An event whose startTime is not a finite number (JSON.parse reads 1e400 as
# Infinity) is left out: the page has no time to show for it.
class Workshop < Data.define(:name, :starts_at, :link, :picture)
  # The first `limit` workshops of `events` that start now or later, soonest first. Unusable events are left out,
  # logged and reported (FeedItems). Raises FeedItems::Unreadable when the events are not a list.
  def self.upcoming(events, limit: 5)
    raise FeedItems::Unreadable, "events is not a list" unless events.is_a?(Array)

    now = Time.current.change(usec: 0)
    FeedItems.usable("Workshop events", events.map { |event| from_event(event) })
             .select { |workshop| workshop.starts_at >= now }
             .sort_by(&:starts_at)
             .first(limit)
  end

  # The workshop of one event, or the reason (a Symbol) it cannot be shown.
  def self.from_event(event)
    return :not_an_object unless event.is_a?(Hash)

    start_ms = event["startTime"]
    return :start_time_unreadable unless start_ms.is_a?(Numeric) && start_ms.finite?

    new(name: event["name"], starts_at: Time.zone.at(start_ms.to_i / 1000),
        link: event["link"], picture: event["picture"])
  end
  private_class_method :from_event
end
