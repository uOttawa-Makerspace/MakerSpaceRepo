# frozen_string_literal: true

require "openssl"
require "active_support/encrypted_configuration"

# The credentials of the test environment (config/application.rb). Every value is made up, so the specs run
# without a credentials key (Dependabot, forks) and hold nothing that reaches a real service. Nothing is read
# from an encrypted file or a key, even when a key is there.
#
# A spec that needs a new value adds it to `values`. A section that is left out reads as "not configured".
# The database is not set here: DB_HOST, DB_USERNAME and the other variables, or the defaults of config/database.yml.
class TestCredentials < ActiveSupport::EncryptedConfiguration
  SHOPIFY = {
    shop_name: "fake-shop", api_key: "fake_api_key", password: "shpat_test_fake", api_version: "2026-10"
  }.freeze

  def initialize
    super(config_path: __FILE__, key_path: __FILE__, env_key: "TEST_CREDENTIALS_HAVE_NO_KEY",
          raise_if_missing_key: false)
  end

  def key = nil

  def read = ""

  def config
    @config ||= values
  end

  private

  def values
    {
      secret_key_base: "made-up-secret-key-base-for-tests-only-" * 3,
      test: {
        calendar: { makerspace: "makerspace@calendar.invalid", brunsfield: "brunsfield@calendar.invalid" },
        cloudflare: { turnstile: { site_key: "made-up-site-key", secret_key: "made-up-turnstile-secret" } },
        github: { ceed_issues: { app_id: "1000001", installation_id: "2000002", private_key: private_key } },
        google: google_service_account,
        shopify: SHOPIFY.merge(webhook: "made-up-webhook-secret"),
        # With SMTP settings, mail links point at makerepo.com (config/initializers/smtp.rb). Specs deliver to memory.
        smtp: { amazon_ses: smtp_settings }
      }
    }
  end

  def smtp_settings
    { address: "smtp.invalid", port: 587, user_name: "made-up-user", password: "made-up-password" }
  end

  def google_service_account
    {
      type: "service_account", project_id: "made-up-project", private_key_id: "made-up-key-id",
      client_email: "made-up@made-up-project.invalid", private_key: private_key
    }
  end

  # Generated in each process, so that no private key is committed.
  def private_key
    @private_key ||= OpenSSL::PKey::RSA.new(2048).to_pem
  end
end
