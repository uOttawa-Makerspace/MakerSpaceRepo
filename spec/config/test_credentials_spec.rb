# frozen_string_literal: true

require "rails_helper"
require "open3"

# The test environment has its own made-up credentials (config/test_credentials.rb), with or without a key.
RSpec.describe "Credentials in the test environment" do
  describe "in this process" do
    let(:credentials) { Rails.application.credentials }

    # Stops before any value is read or compared when something else is in place, so that no failure can print one.
    before do
      next if credentials.instance_of?(TestCredentials)

      raise "The test environment does not use config/test_credentials.rb: see config/application.rb"
    end

    it "gives every credentials reader the made-up values" do
      expect(Rails.application.secret_key_base).to start_with("made-up-secret-key-base")
      expect(credentials.dig(:test, :calendar, :makerspace)).to eq("makerspace@calendar.invalid")
      expect(credentials.dig(:test, :calendar, :brunsfield)).to eq("brunsfield@calendar.invalid")
      expect(credentials[:test][:cloudflare][:turnstile][:secret_key]).to eq("made-up-turnstile-secret")
      expect(credentials.dig(:test, :shopify, :password)).to eq("shpat_test_fake")
      expect(ShopifyApp.configuration.secret).to eq("made-up-webhook-secret")
      expect(ActionMailer::Base.smtp_settings).to include(address: "smtp.invalid", user_name: "made-up-user")
      expect(GoogleCalendar::ServiceAccount).to be_configured
      expect(GithubIssuesService).to be_configured
    end

    it "has private keys that can be parsed, generated here" do
      keys = [credentials.dig(:test, :google, :private_key), credentials[:test].github.ceed_issues.private_key]
      keys.each do |pem|
        expect(OpenSSL::PKey::RSA.new(pem)).to be_private
      end
    end
  end

  describe "in a process that is given a key" do
    # ENV["RAILS_MASTER_KEY"] wins over a key file. This one is made up, so decrypting anything with it fails the
    # command.
    def with_a_made_up_key(*command)
      environment = { "RAILS_ENV" => "test", "RAILS_MASTER_KEY" => "0" * 32 }
      Open3.capture2e(environment, RbConfig.ruby, "bin/rails", *command, chdir: Rails.root.to_s)
    end

    it "boots without decrypting anything when a key is there" do
      script = 'print Rails.application.credentials.class, " ", ' \
               'Rails.application.secret_key_base.start_with?("made-up")'
      output, status = with_a_made_up_key("runner", script)

      expect(status).to be_success, output
      expect(output.lines.last).to eq("TestCredentials true")
    end

    # A rake task reads database.yml before it loads the environment.
    it "runs a database task without decrypting anything when a key is there" do
      output, status = with_a_made_up_key("db:version")

      expect(status).to be_success, output
      expect(output).to include("Current version:")
    end
  end
end
