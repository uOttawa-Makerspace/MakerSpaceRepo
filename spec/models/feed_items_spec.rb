# frozen_string_literal: true

require "rails_helper"

RSpec.describe FeedItems, type: :model, mutant_expression: "FeedItems*" do
  let(:reports) { [] }

  before do
    allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
    allow(Rails.logger).to receive(:warn)
    allow(Rails.logger).to receive(:error)
  end

  describe ".usable" do
    it "returns the values in order and reports nothing when no item was left out" do
      expect(described_class.usable("Feed", [1, "two", nil])).to eq([1, "two", nil])
      expect(reports).to be_empty
      expect(Rails.logger).not_to have_received(:warn)
    end

    it "drops the reasons, logs and reports them once, counted by reason, under the feed's name" do
      values = described_class.usable("Feed", [:a, 1, :b, 2, :a])

      expect(values).to eq([1, 2])
      expect(Rails.logger).to have_received(:warn).with("Feed: 3 items left out (a: 2, b: 1)")
      expect(reports.size).to eq(1)
      error, opts = reports.first
      expect(error).to be_a(described_class::Problem)
      expect(error.message).to eq("Feed: 3 items left out")
      expect(opts).to eq(handled: true, severity: :warning, context: { feed: "Feed", left_out: { a: 2, b: 1 } })
    end

    it "keeps a value that is not a Symbol even when it looks like a reason" do
      expect(described_class.usable("Feed", ["a", :a])).to eq(["a"])
    end

    it "does not expose the report helper" do
      expect { described_class.report_left_out("Feed", {}) }.to raise_error(NoMethodError)
    end
  end

  # module_function leaves a private instance copy of each method beside the module's own, and mutant mutates the
  # instance copy: calling it through an includer (here, a public wrapper) is what exercises it.
  describe "as a mixin" do
    let(:host) do
      Class.new do
        include FeedItems

        def run(*args) = usable(*args)
      end.new
    end

    it "reports the items left out through the instance copy of usable" do
      expect(host.run("Feed", [:a, 1, :a, :b])).to eq([1])
      expect(Rails.logger).to have_received(:warn).with("Feed: 3 items left out (a: 2, b: 1)")
      error, opts = reports.first
      expect(error.message).to eq("Feed: 3 items left out")
      expect(opts).to eq(handled: true, severity: :warning, context: { feed: "Feed", left_out: { a: 2, b: 1 } })
    end
  end

  describe ".web_url" do
    {
      "https://example.test/a.png" => "https://example.test/a.png",
      "  http://example.test/x?y=1 \n" => "http://example.test/x?y=1",
      "HTTPS://EXAMPLE.test" => "HTTPS://EXAMPLE.test",
      "https://fr.example.test/wiki/Énergie?q=été" => "https://fr.example.test/wiki/Énergie?q=été",
      "https://énergie.example.test/" => "https://énergie.example.test/"
    }.each do |input, expected|
      it "returns #{input.inspect} as #{expected.inspect}" do
        expect(described_class.web_url(input)).to eq(expected)
      end
    end

    [
      nil, "", "   ", "javascript:alert(1)", "ftp://example.test/a", "/relative/path", "example.test/a",
      "https://", "http:///nohost", "https://exa mple.test", "mailto:a@example.test", "mailto:someone", "mailto:",
      "gid:x", "ftp://example.test/?\nhttps://example.test", "\u00A0https://example.test", "https\uFF1A//example.test",
      42, ["https://example.test"]
    ].each do |input|
      it "returns nil for #{input.inspect}" do
        expect(described_class.web_url(input)).to be_nil
      end
    end
  end

  describe ".request" do
    it "returns the block's result" do
      expect(described_class.request { :answer }).to eq(:answer)
    end

    [Errno::ECONNREFUSED, IOError, SocketError, Timeout::Error, Net::ReadTimeout, Net::HTTPBadResponse,
     Net::HTTPHeaderSyntaxError, OpenSSL::SSL::SSLError, Zlib::DataError].each do |error|
      it "turns #{error} into an Unreadable naming only the class, whatever the message" do
        expect { described_class.request { raise error, "secret-token" } }
          .to raise_error(described_class::Unreadable) { |e|
            expect(e.message).to eq(error.name)
            expect(e.message).not_to include("secret")
          }
      end
    end

    it "also wraps the errors the caller names" do
      custom = Class.new(StandardError) { def self.name = "Custom::Refused" }
      expect { described_class.request(custom) { raise custom, "token" } }
        .to raise_error(described_class::Unreadable, "Custom::Refused")
    end

    it "lets an error that is neither a network error nor named through" do
      expect { described_class.request { raise ArgumentError, "bug" } }.to raise_error(ArgumentError, "bug")
      expect { described_class.request(IOError) { raise KeyError, "bug" } }.to raise_error(KeyError, "bug")
    end
  end

  describe ".report_unreadable" do
    it "logs and reports an Unreadable with its own message and its own class as the error" do
      described_class.report_unreadable("Feed", described_class::Unreadable.new("HTTP 500"))

      expect(Rails.logger).to have_received(:error).with("Failed to fetch Feed: HTTP 500")
      error, opts = reports.first
      expect(error).to be_a(described_class::Unreadable)
      expect(error.message).to eq("Feed could not be read: HTTP 500")
      expect(opts).to eq(handled: true, severity: :warning,
                         context: { feed: "Feed", error: "FeedItems::Unreadable" })
    end

    it "names only the class of any other error, never its text, and the class of the cause when there is one" do
      inner = IOError.new("inner secret")
      outer = begin
        begin
          raise inner
        rescue IOError
          raise JSON::ParserError, "outer secret"
        end
      rescue JSON::ParserError => e
        e
      end

      described_class.report_unreadable("Feed", outer)

      expect(Rails.logger).to have_received(:error).with("Failed to fetch Feed: JSON::ParserError")
      error, opts = reports.first
      expect(error.message).to eq("Feed could not be read: JSON::ParserError")
      expect(opts[:context]).to eq(feed: "Feed", error: "IOError")
    end

    it "uses the error's own class when it has no cause" do
      described_class.report_unreadable("Feed", JSON::ParserError.new("x"))
      expect(reports.first.last[:context]).to eq(feed: "Feed", error: "JSON::ParserError")
    end
  end

  describe "constants" do
    it "treats Unreadable and JSON::ParserError as the failures a page handles" do
      expect(described_class::FAILURES).to contain_exactly(described_class::Unreadable, JSON::ParserError)
    end
  end

  describe "subclasses of the kinds it recognises" do
    it "treats a subclass of Unreadable as an Unreadable and names its message" do
      subclass = Class.new(described_class::Unreadable)
      described_class.report_unreadable("Feed", subclass.new("HTTP 503"))

      expect(Rails.logger).to have_received(:error).with("Failed to fetch Feed: HTTP 503")
    end
  end
end
