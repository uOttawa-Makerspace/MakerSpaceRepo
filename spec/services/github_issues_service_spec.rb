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

  it "is offline in the test environment's own configuration, so a console or runner never reaches GitHub" do
    expect(TEST_ENVIRONMENT_GITHUB_OFFLINE).to be(true)
  end

  describe "#create_issue" do
    let(:issue_url) { "https://api.github.com/repos/uOttawa-Makerspace/CEED-Issues/issues" }

    def create_issue = described_class.new.create_issue(reporter: "Pat", title: "Title", body: "Text")

    it "opens the issue through the GitHub API and returns it" do
      stub_request(:post, issue_url).to_return(status: 201, body: { number: 9 }.to_json, headers: { "Content-Type" => "application/json" })

      expect(create_issue[:number]).to eq(9)
      expect(WebMock).to(have_requested(:post, issue_url).with do |req|
        JSON.parse(req.body).values_at("title", "labels") == ["Title", %w[bug-report user-submitted]]
      end)
    end

    it "answers false when GitHub refuses the issue" do
      stub_request(:post, issue_url).to_return(status: 500, body: "{}", headers: { "Content-Type" => "application/json" })

      expect(create_issue).to be(false)
    end

    it "answers a fixed number and calls nothing while the app is offline, as in development" do
      Rails.configuration.x.github_issues.offline = true
      expect(create_issue).to eq(number: "111")
      expect(WebMock).not_to have_requested(:post, /api\.github\.com/)
    end
  end
end
