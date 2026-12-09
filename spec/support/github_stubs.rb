# frozen_string_literal: true

# GithubIssuesService builds a real Octokit client in every environment except development. The test environment's own
# config is offline (config/environments/test.rb), so a console or runner never reaches GitHub; specs run with it off
# so they exercise the real client against WebMock, and stub api.github.com where they file a help request:
#
#   include_context "with GitHub issues stubbed"   # token and issue calls answer; issue number 111
#
# The shared context exposes token_call and issue_call, the WebMock stubs, for specs that check the requests.
# What config/environments/test.rb set, read before any example turns it off (pinned in github_issues_service_spec.rb).
TEST_ENVIRONMENT_GITHUB_OFFLINE = Rails.configuration.x.github_issues.offline

RSpec.configure do |config|
  config.around do |example|
    options = Rails.configuration.x.github_issues
    before = options.offline
    options.offline = false
    example.run
  ensure
    options.offline = before
  end
end

RSpec.shared_context "with GitHub issues stubbed" do
  let(:github_issue_number) { 111 }
  let!(:token_call) do
    installation_id = Rails.application.credentials[:test].github.ceed_issues.installation_id
    stub_request(:post, "https://api.github.com/app/installations/#{installation_id}/access_tokens")
      .to_return(status: 201, body: { token: "installation-token" }.to_json,
                 headers: { "Content-Type" => "application/json" })
  end
  let!(:issue_call) do
    stub_request(:post, "https://api.github.com/repos/uOttawa-Makerspace/CEED-Issues/issues")
      .to_return(status: 201, body: { number: github_issue_number }.to_json,
                 headers: { "Content-Type" => "application/json" })
  end
end
