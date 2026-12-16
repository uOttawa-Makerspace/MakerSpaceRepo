# frozen_string_literal: true

# What a page keeps of the items an outside feed sent. A reader turns each raw item into a value, or into the reason
# (a Symbol) it cannot be shown; the reasons are logged and reported as one warning per read, counted by reason, never
# with the feed's text.
module FeedItems
  # Raised only to be reported (Rails.error.report): items of a feed were left out.
  Problem = Class.new(StandardError)

  module_function

  # The values among `items` (what the reader made of each raw item); the reasons among them are logged and reported
  # under the feed's name.
  def usable(feed, items)
    reasons, values = items.partition { |item| item.is_a?(Symbol) }
    report_left_out(feed, reasons.tally) if reasons.any?
    values
  end

  def report_left_out(feed, counts)
    message = "#{feed}: #{counts.values.sum} items left out"
    Rails.logger.warn("#{message} (#{counts.map { |reason, count| "#{reason}: #{count}" }.join(', ')})")
    Rails.error.report(Problem.new(message), handled: true, severity: :warning,
                                             context: { feed: feed, left_out: counts })
  end
end
