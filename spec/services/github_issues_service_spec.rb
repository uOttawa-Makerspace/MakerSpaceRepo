require "rails_helper"

RSpec.describe GithubIssuesService do
  let(:installation_id) { Rails.application.credentials[:test].github.ceed_issues.installation_id }

  before do
    stub_request(:post, "https://api.github.com/app/installations/#{installation_id}/access_tokens")
      .to_return(status: 201, body: { token: "installation-token" }.to_json,
                 headers: { "Content-Type" => "application/json" })
  end

  it "bounds the GitHub calls and keeps Octokit's own headers" do
    options = described_class.new.client.connection_options
    expect(options[:request]).to eq(open_timeout: 5, timeout: 20)
    expect(options[:headers]).to eq(Octokit::Default.connection_options[:headers])
  end

  it "gives each client its own connection options" do
    first = described_class.new.client
    second = described_class.new.client
    expect(first.connection_options).not_to be(second.connection_options)
  end

  describe ".configured?" do
    let(:credentials) { { app_id: "1", private_key: "key", installation_id: "2" } }

    it "is true only when the app id, private key and installation id are all set" do
      expect(described_class.configured?(credentials)).to be(true)
      expect(described_class.configured?(credentials.except(:installation_id))).to be(false)
      expect(described_class.configured?(credentials.merge(app_id: " "))).to be(false)
    end

    it "finds the app set up in this environment's credentials" do
      expect(described_class.configured?).to be(true)
    end

    it "reads this environment's credentials by default" do
      allow(Rails.application.credentials).to receive(:dig).and_call_original
      allow(Rails.application.credentials).to receive(:dig).with(:test, :github, :ceed_issues).and_return(nil)

      expect(described_class.configured?).to be(false)
    end
  end

  # Everything below answers at GitHub's address; nothing leaves the test.
  describe "the GitHub app token" do
    include ActiveSupport::Testing::TimeHelpers

    let(:settings) { Rails.application.credentials[:test].github.ceed_issues }
    let(:token_url) { "https://api.github.com/app/installations/#{installation_id}/access_tokens" }
    let(:start) { Time.utc(2026, 3, 10, 12, 0, 0) }

    before { travel_to(start) }

    # The claims of the JWT sent with the token request, its signature checked against the app's key.
    def signed_claims
      jwt = nil
      expect(a_request(:post, token_url).with { |request| jwt = request.headers["Authorization"][/\ABearer (.+)/, 1] })
        .to have_been_made.once
      key = OpenSSL::PKey::RSA.new(settings.private_key).public_key
      JWT.decode(jwt, key, true, algorithm: "RS256").first
    end

    it "asks for the installation's token with a JWT signed by the app, dated a minute back and good for 9 minutes" do
      described_class.new.client

      expect(signed_claims).to eq("iat" => start.to_i - 60, "exp" => start.to_i + 540, "iss" => settings.app_id)
    end

    it "answers with a client that acts with that token" do
      expect(described_class.new.client.access_token).to eq("installation-token")
    end

    it "keeps the token until 5 minutes before its hour is up, then asks again" do
      service = described_class.new
      first = service.client

      travel_to(start + 3299.seconds)
      expect(service.client).to be(first)
      expect(a_request(:post, token_url)).to have_been_made.once

      travel_to(start + 3300.seconds)
      expect(service.client).not_to be(first)
      expect(a_request(:post, token_url)).to have_been_made.twice
    end

    it "asks again when the token's hour has long passed" do
      service = described_class.new
      service.client

      travel_to(start + 2.hours)
      service.client

      expect(a_request(:post, token_url)).to have_been_made.twice
    end

    it "logs and raises when GitHub refuses the app" do
      stub_request(:post, token_url).to_return(status: 401, body: { message: "Bad credentials" }.to_json,
                                               headers: { "Content-Type" => "application/json" })
      allow(Rails.logger).to receive(:error)

      expect { described_class.new.client }.to raise_error(Octokit::Unauthorized)
      expect(Rails.logger).to have_received(:error).with(an_instance_of(Octokit::Unauthorized))
    end
  end

  describe "#create_issue" do
    let(:issues_url) { "https://api.github.com/repos/uOttawa-Makerspace/CEED-Issues/issues" }
    let(:report) { { reporter: "Ada Tester", title: "Printer page is blank", body: "Nothing shows after sign in." } }

    def answer_issue(status: 201, body: { number: 42 })
      stub_request(:post, issues_url)
        .to_return(status: status, body: body.to_json, headers: { "Content-Type" => "application/json" })
    end

    it "files nothing and asks GitHub nothing in the test environment, answering a stand-in number" do
      expect(described_class.new.create_issue(**report)).to eq(number: "111")
      expect(a_request(:any, /api\.github\.com/)).not_to have_been_made
    end

    it "files nothing in development either" do
      allow(Rails.env).to receive_messages(test?: false, development?: true)

      expect(described_class.new.create_issue(**report)).to eq(number: "111")
      expect(a_request(:any, /api\.github\.com/)).not_to have_been_made
    end

    context "outside test and development" do
      before { allow(Rails.env).to receive(:test?).and_return(false) }

      it "files the report in the issues repository under its title and labels, and answers the new issue" do
        answer_issue

        expect(described_class.new.create_issue(**report).number).to eq(42)
        sent = a_request(:post, issues_url).with do |request|
          payload = JSON.parse(request.body)
          payload.values_at("title", "labels") == ["Printer page is blank", %w[bug-report user-submitted]] &&
            request.headers["Authorization"] == "token installation-token"
        end
        expect(sent).to have_been_made.once
      end

      it "writes who reported it, what they wrote and where the issue came from" do
        written = nil
        answer_issue.with { |request| written = JSON.parse(request.body)["body"] }

        described_class.new.create_issue(**report)

        # The blank line above --- matters: without it, Markdown makes a heading of the last paragraph.
        expect(written).to eq(<<~BODY)
          **Reported by:** Ada Tester

          ### Description
          Nothing shows after sign in.

          ---
          *This issue was automatically generated from the application bug report form.*
        BODY
      end

      it "answers false and logs why when GitHub refuses the issue" do
        answer_issue(status: 422, body: { message: "Validation Failed" })
        allow(Rails.logger).to receive(:error)

        expect(described_class.new.create_issue(**report)).to be(false)
        expect(Rails.logger).to have_received(:error).with(/\AGitHub API Error: .*Validation Failed/)
      end
    end
  end
end
