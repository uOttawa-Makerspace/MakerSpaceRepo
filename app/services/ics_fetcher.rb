# frozen_string_literal: true

require "ipaddr"
require "net/http"
require "socket"

# Fetches an ICS feed from a URL a person typed in (staff external calendars, a space's calendars). Only http and
# https on their default ports are fetched, and only from public addresses: the host is resolved here, every address
# it resolves to must be public, and the connection is made to the address that was checked. A redirect is followed
# (a few times) only after the same checks on its target. A feed is read up to a size limit and within a total time.
module IcsFetcher
  class Refused < StandardError; end

  MAX_REDIRECTS = 3
  MAX_BYTES = 5.megabytes
  # For one feed, its redirects included.
  MAX_SECONDS = 15
  BLOCKED_RANGES = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.0.2.0/24
    192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
    ::/128 ::1/128 64:ff9b::/96 100::/64 2001:db8::/32 fc00::/7 fe80::/10 ff00::/8
  ].map { |range| IPAddr.new(range) }.freeze

  # Whether the text is an http(s) (or webcal, the usual alias for https) URL with a host, on the scheme's default
  # port, without a login in it.
  def self.fetchable_url?(url)
    uri = URI.parse(https_for_webcal(url.to_s.strip))
    uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil? && uri.port == uri.default_port
  rescue URI::InvalidURIError
    false
  end

  # The host of a link, or nil when it cannot be read. The path and query are left out: a private calendar link
  # carries its secret there, so only the host is shown to people or written to logs.
  def self.host(url)
    URI.parse(url.to_s.strip).host
  rescue URI::InvalidURIError
    nil
  end

  # The body of the feed, or nil when the server does not answer with one. Raises Refused for a URL that may not be
  # fetched, or a feed that is too large or too slow; network errors are the caller's to rescue.
  def self.get(url, timeout: 10)
    # A thread of its own: at the limit the caller goes on, and only the reader waits for the connection to close.
    # It hands its error over as a value, so one that comes after the limit stays in the thread.
    reader = Thread.new do
      follow(parse(url), timeout)
    rescue StandardError => e
      e
    end
    raise Refused, "feed too slow" unless reader.join(MAX_SECONDS)

    result = reader.value
    raise result if result.is_a?(StandardError)

    result
  ensure
    reader&.kill
  end

  def self.follow(uri, timeout)
    (MAX_REDIRECTS + 1).times do
      response, body = request(uri, timeout)
      return body if response.is_a?(Net::HTTPSuccess)
      return nil unless response.is_a?(Net::HTTPRedirection) && response["location"].present?

      uri = parse(URI.join(uri, response["location"]).to_s)
    end
    nil
  end
  private_class_method :follow

  def self.parse(url)
    raise Refused, "not a fetchable URL" unless fetchable_url?(url)

    URI.parse(https_for_webcal(url.to_s.strip))
  end
  private_class_method :parse

  def self.https_for_webcal(url)
    url.sub(/\Awebcals?:\/\//i, "https://")
  end
  private_class_method :https_for_webcal

  def self.request(uri, timeout)
    address = public_address(uri.host)
    http = Net::HTTP.new(uri.host, uri.port, nil) # no proxy: an http_proxy setting must not bypass the checked address
    http.ipaddr = address # connect to the address that was checked, not to a second lookup
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = http.read_timeout = timeout
    http.ignore_eof = false # a body cut off before its announced length is an error, not a shorter feed
    # The answer and, when it is a feed, its body. Returning from the block closes the connection.
    http.request(Net::HTTP::Get.new(uri.request_uri)) do |response|
      return [response, (read_body(response) if response.is_a?(Net::HTTPSuccess))]
    end
  end
  private_class_method :request

  # The body, read up to the size limit.
  def self.read_body(response)
    body = +""
    response.read_body do |chunk|
      body << chunk
      raise Refused, "feed too large" if body.bytesize > MAX_BYTES
    end
    body
  end
  private_class_method :read_body

  def self.public_address(host)
    addresses = resolve(host).map { |address| unmap(IPAddr.new(address)) }
    raise Refused, "host does not resolve" if addresses.empty?
    raise Refused, "host is not public" if addresses.any? { |ip| BLOCKED_RANGES.any? { |range| range.include?(ip) } }

    addresses.first.to_s
  rescue IPAddr::Error
    raise Refused, "host is not public" # an address that cannot be read (a scoped IPv6 one, say) is not a public one
  end
  private_class_method :public_address

  def self.resolve(host)
    literal = host.delete_prefix("[").delete_suffix("]")
    return [literal] if ip_literal?(literal)

    Addrinfo.getaddrinfo(host, nil, nil, :STREAM).map(&:ip_address).uniq
  rescue SocketError
    []
  end

  def self.ip_literal?(text)
    IPAddr.new(text)
    true
  rescue IPAddr::Error
    false
  end

  def self.unmap(ip)
    ip.ipv4_mapped? ? ip.native : ip
  end
  private_class_method :unmap
end
