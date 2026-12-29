# frozen_string_literal: true

require "rails_helper"

RSpec.describe IcsFetcher do
  before { allow(described_class).to receive(:resolve).and_call_original }

  def resolves(host, *addresses)
    allow(Addrinfo).to receive(:getaddrinfo).with(host, nil, nil, :STREAM).and_return(addresses.map { |a| Addrinfo.ip(a) })
  end

  it "gives only the host of a link, or nil when it cannot be read" do
    expect(described_class.host("https://cal.test/private/token/a.ics?key=1")).to eq("cal.test")
    expect(described_class.host("not a link")).to be_nil
  end

  it "returns the body of a feed on a public address" do
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/a.ics").to_return(status: 200, body: "BEGIN:VCALENDAR")
    expect(described_class.get("https://cal.test/a.ics")).to eq("BEGIN:VCALENDAR")
  end

  it "returns nil when the server does not answer with a feed" do
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/a.ics").to_return(status: 503)
    expect(described_class.get("https://cal.test/a.ics")).to be_nil
  end

  it "refuses URLs that are not plain http or https" do
    ["file:///etc/passwd", "ftp://cal.test/a.ics", "https://cal.test:8443/a.ics", "https://u:p@cal.test/a.ics", "nope"].each do |url|
      expect { described_class.get(url) }.to raise_error(described_class::Refused), url
    end
  end

  it "refuses private, loopback, link-local and unspecified addresses, written out or reached through a name" do
    %w[127.0.0.1 10.1.2.3 172.16.0.5 192.168.1.1 169.254.169.254 0.0.0.0 100.64.0.1].each do |ip|
      expect { described_class.get("http://#{ip}/a.ics") }.to raise_error(described_class::Refused), ip
    end
    ["[::1]", "[fd00::1]", "[::ffff:127.0.0.1]"].each do |ip|
      expect { described_class.get("http://#{ip}/a.ics") }.to raise_error(described_class::Refused), ip
    end
    resolves("internal.test", "10.0.0.8")
    expect { described_class.get("https://internal.test/a.ics") }.to raise_error(described_class::Refused)
    resolves("mixed.test", "93.184.216.34", "127.0.0.1")
    expect { described_class.get("https://mixed.test/a.ics") }.to raise_error(described_class::Refused)
    expect(a_request(:any, /./)).not_to have_been_made
  end

  it "refuses a host that does not resolve" do
    allow(Addrinfo).to receive(:getaddrinfo).and_raise(SocketError)
    expect { described_class.get("https://gone.test/a.ics") }.to raise_error(described_class::Refused)
  end

  it "checks the target of a redirect too" do
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/a.ics").to_return(status: 302, headers: { "Location" => "http://127.0.0.1/secret" })
    expect { described_class.get("https://cal.test/a.ics") }.to raise_error(described_class::Refused)
  end

  it "follows a redirect to a public address, a few times at most" do
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/a.ics").to_return(status: 301, headers: { "Location" => "/b.ics" })
    stub_request(:get, "https://cal.test/b.ics").to_return(status: 200, body: "OK")
    expect(described_class.get("https://cal.test/a.ics")).to eq("OK")

    stub_request(:get, "https://cal.test/loop.ics").to_return(status: 302, headers: { "Location" => "/loop.ics" })
    expect(described_class.get("https://cal.test/loop.ics")).to be_nil
  end

  # the connection never goes through a proxy named in the environment, so the checked address is the one used
  it "connects directly even when a proxy is set in the environment" do
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/a.ics").to_return(status: 200, body: "OK")
    connections = []
    allow(Net::HTTP).to receive(:new).and_wrap_original { |m, *args| m.call(*args).tap { |http| connections << http } }
    saved = ENV.values_at("http_proxy", "https_proxy")
    begin
      ENV["http_proxy"] = ENV["https_proxy"] = "http://proxy.test:3128"
      expect(described_class.get("https://cal.test/a.ics")).to eq("OK")
    ensure
      ENV["http_proxy"], ENV["https_proxy"] = saved
    end
    expect(connections.map(&:proxy_from_env?)).to eq([false])
  end

  # an address the resolver returns that cannot be read is a refusal, not an IPAddr::Error
  it "refuses a host whose address cannot be parsed, such as a scoped IPv6 one" do
    ["fe80::1%eth0", "fe80::1%", "not-an-address", "2606:4700::1%\u0000"].each do |address|
      allow(Addrinfo).to receive(:getaddrinfo).with("odd.test", nil, nil, :STREAM)
        .and_return([instance_double(Addrinfo, ip_address: address)])
      expect { described_class.get("https://odd.test/a.ics") }.to raise_error(described_class::Refused), address
    end
    expect(a_request(:any, /./)).not_to have_been_made
  end

  # webcal:// is the usual alias for https and is fetched as https
  it "fetches a webcal link over https, with every other rule unchanged" do
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/a.ics").to_return(status: 302, headers: { "Location" => "webcal://cal.test/b.ics" })
    stub_request(:get, "https://cal.test/b.ics").to_return(status: 200, body: "OK")
    expect(described_class.get("webcal://cal.test/a.ics")).to eq("OK")
    expect(described_class.fetchable_url?("WEBCAL://cal.test/a.ics")).to be(true)
    ["webcal://u:p@cal.test/a.ics", "webcal://cal.test:8080/a.ics", "webcal:///a.ics"].each do |url|
      expect(described_class.fetchable_url?(url)).to be(false), url
    end
    expect { described_class.get("webcal://127.0.0.1/a.ics") }.to raise_error(described_class::Refused)
  end

  # The connections made while the block runs.
  def connections
    made = []
    allow(Net::HTTP).to receive(:new).and_wrap_original do |original, *args|
      original.call(*args).tap { |http| made << http }
    end
    yield
    made
  end

  it "connects to the checked address, encrypted for https only, waiting ten seconds unless told otherwise" do
    resolves("cal.test", "93.184.216.34", "93.184.216.35")
    stub_request(:get, "https://cal.test/a.ics?key=1").to_return(body: "OK")
    stub_request(:get, "http://cal.test/a.ics").to_return(body: "OK")

    made = connections do
      described_class.get("https://cal.test/a.ics?key=1")
      described_class.get("http://cal.test/a.ics", timeout: 3)
    end

    expect(made.map { |http| [http.ipaddr, http.use_ssl?, http.open_timeout, http.read_timeout] })
      .to eq([["93.184.216.34", true, 10, 10], ["93.184.216.34", false, 3, 3]])
  end

  it "raises a network error to its caller, and prints nothing about it" do
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/a.ics").to_raise(Errno::ECONNRESET)

    expect { expect { described_class.get("https://cal.test/a.ics") }.to raise_error(Errno::ECONNRESET) }
      .not_to output.to_stderr
  end

  it "fetches from a public address written in the link, an IPv6 one or an IPv4 one in IPv6 form" do
    stub_request(:get, "https://[2606:4700::1111]/a.ics").to_return(body: "six")
    stub_request(:get, "https://[::ffff:93.184.216.34]/a.ics").to_return(body: "mapped")

    made = connections do
      expect(described_class.get("https://[2606:4700::1111]/a.ics")).to eq("six")
      expect(described_class.get("https://[::ffff:93.184.216.34]/a.ics")).to eq("mapped")
    end

    expect(made.map(&:ipaddr)).to eq(["2606:4700::1111", "93.184.216.34"])
  end

  it "follows three redirects and no fourth" do
    resolves("cal.test", "93.184.216.34")
    (0..3).each { |hop| stub_request(:get, "https://cal.test/#{hop}").to_return(status: 302, headers: { "Location" => "/#{hop + 1}" }) }
    stub_request(:get, "https://cal.test/4").to_return(body: "too far")

    expect(described_class.get("https://cal.test/1")).to eq("too far")
    expect(described_class.get("https://cal.test/0")).to be_nil
    expect(a_request(:get, "https://cal.test/4")).to have_been_made.once
  end

  it "gives nothing for a redirect with nowhere to go, or a Location on an answer that is not a redirect" do
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/nowhere").to_return(status: 302)
    stub_request(:get, "https://cal.test/blank").to_return(status: 302, headers: { "Location" => "" })
    stub_request(:get, "https://cal.test/error").to_return(status: 503, headers: { "Location" => "/feed" })
    stub_request(:get, "https://cal.test/feed").to_return(body: "OK")

    %w[nowhere blank error].each { |path| expect(described_class.get("https://cal.test/#{path}")).to be_nil, path }
    expect(a_request(:get, "https://cal.test/feed")).not_to have_been_made
  end

  it "takes a feed up to the size limit and refuses a larger one, and reads an answer without a body as empty" do
    stub_const("IcsFetcher::MAX_BYTES", 4)
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/fits").to_return(body: "1234")
    stub_request(:get, "https://cal.test/big").to_return(body: "12345")
    stub_request(:get, "https://cal.test/empty").to_return(status: 204)

    expect(described_class.get("https://cal.test/fits")).to eq("1234")
    expect(described_class.get("https://cal.test/empty")).to eq("")
    expect { described_class.get("https://cal.test/big") }.to raise_error(described_class::Refused, "feed too large")
  end

  it "says why a link is refused" do
    resolves("internal.test", "10.0.0.8")
    resolves("empty.test")

    { "ftp://cal.test/a.ics" => "not a fetchable URL", "https://internal.test/a.ics" => "host is not public",
      "https://empty.test/a.ics" => "host does not resolve" }.each do |url, why|
      expect { described_class.get(url) }.to raise_error(described_class::Refused, why), url
    end
    allow(Addrinfo).to receive(:getaddrinfo).with("odd.test", nil, nil, :STREAM)
      .and_return([instance_double(Addrinfo, ip_address: "not-an-address")])
    expect { described_class.get("https://odd.test/a.ics") }
      .to raise_error(described_class::Refused, "host is not public")
  end

  it "reads a link with spaces around it, and judges one that is missing or unreadable" do
    resolves("cal.test", "93.184.216.34")
    stub_request(:get, "https://cal.test/a.ics").to_return(body: "OK")

    expect(described_class.get("  webcal://cal.test/a.ics \n")).to eq("OK")
    expect(described_class.fetchable_url?("  https://cal.test/a.ics  ")).to be(true)
    [nil, "", "ftp://cal.test/a.ics", "http://[bad", "/a.ics"].each do |url|
      expect(described_class.fetchable_url?(url)).to be(false), url.inspect
    end
    expect(described_class.host("  https://cal.test/a.ics  ")).to eq("cal.test")
    expect(described_class.host(nil)).to be_nil
  end

  # What the time limit does is done by stopping the caller, so these do not depend on how fast a thread gets anywhere.
  it "ends the reader when the caller is stopped, before it has a connection too" do
    started = Queue.new
    allow(described_class).to receive(:resolve) do
      started << Thread.current
      Queue.new.pop
    end
    caller = Thread.new { described_class.get("https://cal.test/a.ics") }
    reader = started.pop
    Thread.pass until caller.stop? # it waits for the reader

    caller.kill.join

    expect(reader.join(10)).to be(reader)
  end

  it "stops a reader whose connection is not open" do
    ready = Queue.new
    reader = Thread.new do
      Thread.current[:ics_connection] = Net::HTTP.new("cal.test")
      ready << true
      Queue.new.pop
    end
    ready.pop

    expect { IcsFetcher::Connection.stop(reader) }.not_to raise_error
    expect(reader.join(10)).to be(reader)
  end

  # A real server on this machine, for the size and time limits a stubbed request cannot show.
  describe "what it reads from a server" do
    around do |example|
      WebMock.disable!
      @server = TCPServer.new("127.0.0.1", 0)
      @answering = []
      example.run
    ensure
      @accepting&.kill
      @answering.each(&:kill)
      @server&.close
      WebMock.enable!
    end

    before do
      stub_const("IcsFetcher::BLOCKED_RANGES", [])
      resolves("cal.test", "127.0.0.1")
      allow(Net::HTTP).to receive(:new).and_wrap_original do |original, host, _port, *rest|
        original.call(host, @server.addr[1], *rest)
      end
    end

    # Answers each request with the next of the given texts (the last one from then on).
    def serve(*answers)
      @accepting = Thread.new do
        loop do
          socket = @server.accept
          answer = answers.size > 1 ? answers.shift : answers.first
          @answering << Thread.new { answer_on(socket, answer) }
        end
      end
    end

    def answer_on(socket, answer)
      nil until socket.gets.to_s.strip.empty?
      socket.write(answer)
      socket.read unless @hang_up
    rescue IOError, SystemCallError
      nil # the fetcher hung up before everything was written
    ensure
      socket.close
    end

    def answer(body, status: "200 OK", headers: [])
      "#{["HTTP/1.1 #{status}", *headers].join("\r\n")}\r\n\r\n#{body}".b
    end

    def fetch = described_class.get("http://cal.test/a.ics", timeout: 2)

    it "fails when the connection closes before the announced length" do
      @hang_up = true
      serve(answer("BEGIN:VCALENDAR", headers: ["Content-Length: 500"]))
      expect { fetch }.to raise_error(EOFError)
    end

    it "fails when the connection closes before the last chunk" do
      @hang_up = true
      serve(answer("f\r\nBEGIN:VCALENDAR\r\n", headers: ["Transfer-Encoding: chunked"]))
      expect { fetch }.to raise_error(EOFError)
    end

    it "takes what was sent before the close as the feed, when no length is announced" do
      @hang_up = true
      serve(answer("BEGIN:VCALENDAR", headers: ["Connection: close"]))
      expect(fetch).to eq("BEGIN:VCALENDAR")
    end

    it "keeps the last good copy of a calendar when a download ends early" do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      @hang_up = true
      headers = ["Content-Length: 15"]
      serve(answer("BEGIN:VCALENDAR", headers: headers), answer("BEGIN", headers: headers))
      url = "http://cal.test/a.ics"
      ImportedCalendar.download(url)

      expect { ImportedCalendar.download(url) }.to raise_error(EOFError)
      expect(ImportedCalendar.body(url)).to eq("BEGIN:VCALENDAR")
    end

    it "refuses a feed over the size limit" do
      stub_const("IcsFetcher::MAX_BYTES", 1000)
      serve(answer("x" * 1001, headers: ["Content-Length: 5000000"]))
      expect { fetch }.to raise_error(described_class::Refused, "feed too large")
    end

    it "applies the size limit to a compressed feed" do
      stub_const("IcsFetcher::MAX_BYTES", 1000)
      packed = ActiveSupport::Gzip.compress("x" * 100_000)
      serve(answer(packed, headers: ["Content-Encoding: gzip", "Content-Length: #{packed.bytesize}"]))
      expect(packed.bytesize).to be < 1000
      expect { fetch }.to raise_error(described_class::Refused, "feed too large")
    end

    it "gives the whole text of a compressed or chunked answer within the limit" do
      text = "BEGIN:VCALENDAR\r\nSUMMARY:Caf\u00e9\r\nEND:VCALENDAR\r\n"
      packed = ActiveSupport::Gzip.compress(text)
      chunked = "#{text.bytesize.to_s(16)}\r\n#{text}\r\n0\r\n\r\n"
      serve(answer(packed, headers: ["Content-Encoding: gzip", "Content-Length: #{packed.bytesize}"]),
            answer(chunked.b, headers: ["Transfer-Encoding: chunked"]))
      2.times { expect(fetch.b).to eq(text.b) }
    end

    it "gives nothing for an answer that is not a feed" do
      serve(answer("Down", status: "503 Service Unavailable", headers: ["Content-Length: 5000000"]))
      expect(fetch).to be_nil
    end

    it "refuses a feed over the time limit, redirects included" do
      stub_const("IcsFetcher::MAX_SECONDS", 0.5)
      stalled = answer("BEGIN:VCALENDAR", headers: ["Content-Length: 5000000"])
      serve(answer("", status: "302 Found", headers: ["Location: /b.ics", "Content-Length: 0"]), stalled)
      expect { fetch }.to raise_error(described_class::Refused, "feed too slow")

      @accepting.kill.join
      serve("HTTP/1.1 200 OK\r\nX-Slow: and no end")
      expect { fetch }.to raise_error(described_class::Refused, "feed too slow")
    end

    it "refuses a chunked feed over the time limit" do
      stub_const("IcsFetcher::MAX_SECONDS", 0.5)
      serve(answer("ffffff\r\nBEGIN:VCALENDAR", headers: ["Transfer-Encoding: chunked"]))
      expect { described_class.get("http://cal.test/a.ics", timeout: 5) }
        .to raise_error(described_class::Refused, "feed too slow")
    end

    it "hangs up on a chunked feed when the caller is stopped, and keeps the reader's error in its thread" do
      serve(answer("ffffff\r\nBEGIN:VCALENDAR", headers: ["Transfer-Encoding: chunked"]))
      reader = stop_caller_in("read_chunked")

      expect(@answering.first.join(10)).to be(@answering.first) # the server saw the connection close
      expect(reader.join(10)).to be(reader) # join raises an error that left the thread
    end

    it "hangs up on a feed when the caller is stopped" do
      serve(answer("BEGIN:VCALENDAR", headers: ["Content-Length: 5000000"]))
      stop_caller_in("read_body")

      expect(@answering.first.join(10)).to be(@answering.first)
    end

    # Starts a fetch, stops its caller once the reader is in the named method, and gives the reader.
    def stop_caller_in(method)
      others = Thread.list
      caller = Thread.new { described_class.get("http://cal.test/a.ics", timeout: 60) }
      reader = Timeout.timeout(10) do
        Thread.pass until (found = thread_in(method, others)) && @answering.any?
        found
      end
      caller.kill.join # runs the same ensure as the time limit
      reader
    end

    def thread_in(method, others)
      (Thread.list - others).find { |thread| thread.backtrace.to_a.join.include?(method) }
    end
  end
end
