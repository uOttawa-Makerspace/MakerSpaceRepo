# frozen_string_literal: true

module IcsFetcher
  # The connection a fetch is read through. It runs in the fetch's own thread, and IcsFetcher closes it from outside at
  # the time limit.
  module Connection
    # The answer and, when it is a feed, its body. Returning from the block closes the connection.
    def self.request(uri, address, timeout)
      http = open_to(uri, address, timeout)
      Thread.current[:ics_connection] = http # for stop
      http.request(Net::HTTP::Get.new(uri)) do |response|
        return [response, (read_body(response) if response.is_a?(Net::HTTPSuccess))]
      end
    end

    # Ends the fetch's thread and closes its connection. Stopping the thread is not enough: net-http reads on while the
    # thread ends, and waits for a slow server as long as the connection is open.
    def self.stop(reader)
      reader.kill
      reader[:ics_connection]&.finish
    rescue IOError
      # not open: still connecting, or the reader closed it itself
    end

    def self.open_to(uri, address, timeout)
      # No proxy: an http_proxy setting must not bypass the checked address.
      http = Net::HTTP.new(uri.host, uri.port, nil)
      http.ipaddr = address # connect to the address that was checked, not to a second lookup
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = http.read_timeout = timeout
      http.ignore_eof = false # a body cut off before its announced length is an error, not a shorter feed
      http
    end
    private_class_method :open_to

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
  end
end
