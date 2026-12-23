# frozen_string_literal: true

# What a page keeps of the items an outside feed sent. A reader turns each raw item into a value, or into the reason
# (a Symbol) it cannot be shown; the reasons are logged and reported as one warning per read, counted by reason, never
# with the feed's text.
module FeedItems
  # Raised only to be reported (Rails.error.report): items of a feed were left out.
  Problem = Class.new(StandardError)

  # A feed that could not be reached, or whose answer cannot be read as a whole: a network failure (`request`), a
  # status other than success, or a body of the wrong shape. Its message is written here (an error class name, a status,
  # a shape), never taken from the feed. Also what a failed read is reported as (report_unreadable).
  Unreadable = Class.new(StandardError)

  # The families of errors the network layer under an HTTP request raises (Net::HTTP, and HTTParty over it, pass them
  # through): every Errno, closed streams, DNS, timeouts, malformed HTTP, TLS, and gzip bodies Net::HTTP inflates.
  NETWORK_ERRORS = [SystemCallError, IOError, SocketError, Timeout::Error, Net::ProtocolError, Net::HTTPBadResponse,
                    Net::HTTPHeaderSyntaxError, OpenSSL::OpenSSLError, Zlib::Error].freeze

  # What a page handles as a failed feed read: Unreadable, and a body that is not JSON. Anything else is a bug and is
  # not rescued.
  FAILURES = [Unreadable, JSON::ParserError].freeze

  module_function

  # The values among `items` (what the reader made of each raw item); the reasons among them are logged and reported
  # under the feed's name.
  def usable(feed, items)
    reasons, values = items.partition { |item| item.is_a?(Symbol) }
    report_left_out(feed, reasons.tally) if reasons.any?
    values
  end

  # The value, stripped, when it is an absolute http(s) URL with a host, else nil: the only links and pictures a page
  # takes from a feed (ApplicationHelper#http_url uses the same rule). URI reads ASCII only, so accents are encoded for
  # the check, as a browser does; the URL is returned as it was written.
  def web_url(value)
    url = value.to_s.strip
    return unless url.match?(%r{\Ahttps?://}i)

    url if URI.parse(url.gsub(/[^[:ascii:]]/) { |character| URI.encode_uri_component(character) }).host.present?
  rescue URI::InvalidURIError
    nil
  end

  # The block's result (one HTTP request to a feed). A network error (NETWORK_ERRORS), or one of `also` (what the
  # client raises for a refused answer), becomes an Unreadable naming only its class: only the request step is wrapped,
  # so the same kinds of error raised by the code reading the answer still raise.
  def request(*also)
    yield
  rescue *NETWORK_ERRORS, *also => e
    raise Unreadable, e.class.name
  end

  # Logs and reports, as one handled warning, that `feed` could not be read. Only the error's class is named (or the
  # message of an Unreadable, which is written here): a feed's text, or an HTTP error message that can echo an access
  # token, never reaches the log or the report.
  def report_unreadable(feed, error)
    detail = error.is_a?(Unreadable) ? error.message : error.class.name
    Rails.logger.error("Failed to fetch #{feed}: #{detail}")
    context = { feed: feed, error: (error.cause || error).class.name }
    Rails.error.report(Unreadable.new("#{feed} could not be read: #{detail}"), handled: true, severity: :warning,
                                                                              context: context)
  end

  def report_left_out(feed, counts)
    message = "#{feed}: #{counts.values.sum} items left out"
    Rails.logger.warn("#{message} (#{counts.map { |reason, count| "#{reason}: #{count}" }.join(', ')})")
    Rails.error.report(Problem.new(message), handled: true, severity: :warning,
                                             context: { feed: feed, left_out: counts })
  end
  private_class_method :report_left_out
end
