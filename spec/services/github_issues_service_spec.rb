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

    it "reads this environment's credentials by default" do
      allow(Rails.application.credentials).to receive(:dig).and_call_original
      allow(Rails.application.credentials).to receive(:dig).with(:test, :github, :ceed_issues).and_return(nil)

      expect(described_class.configured?).to be(false)
    end
  end
end
