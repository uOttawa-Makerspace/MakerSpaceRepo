# frozen_string_literal: true

source "https://rubygems.org"
ruby file: ".ruby-version"

gem "rails", "~> 8.1"

# Standard libraries
gem "csv"

# Core Application Gems
gem "airbrake"
gem "aws-sdk-s3", require: false
gem "bcrypt", "~> 3.1"
gem "bootsnap", require: false
gem "caxlsx", "~> 4.0"
gem "chartkick"
gem "concurrent-ruby", "~> 1.3", ">= 1.3.7"
gem "excon"
gem "faraday-retry", "~> 2.4"
gem "fastimage", "~> 2.4"
gem "file_validators"
gem "google-apis-calendar_v3"
gem "googleauth"
gem "groupdate"
gem "icalendar"
gem "image_processing"
gem "jbuilder"
gem "mission_control-jobs"
gem "multi_json"
gem "nobspw_rails7"
gem "octokit", "~> 10.0"
gem "pg", "~> 1.6"
gem "puma", "~> 7.2.2"
gem "psych", "~> 5.0"
# Required by config/initializers/quick_random_records.rb: its file loads Active Record.
gem "quick_random_records", "~> 0.3.2", require: false
gem "rack-cors"
gem "redcarpet"
gem "roo", "~> 3.0"
gem "roo-xls"
gem "rrule"
gem "rubyzip", "~> 3.0", require: "zip"
gem "zip_kit", "~> 6.4"
gem "saml_idp", "~> 1.0"
# Database views (reporting_user_years) kept as versioned SQL in db/views and dumped into db/schema.rb
gem "scenic", "1.9.0"
gem "shopify_app", "~> 23.0"
gem "sitemap_generator", "~> 6.3"
gem "solid_cable"
gem "solid_cache", "~> 1.0"
gem "solid_queue", "~> 1.2"
# Stops a migration that is unsafe while the app still serves (config/initializers/strong_migrations.rb)
gem "strong_migrations", "3.0.0"
gem "view_component", "4.19.0"
gem "vite_rails"
gem "youtube_id"
gem "ruby-vips", "~> 2.3.x"
gem 'pagy', '>= 43.6.1'
gem "propshaft"

group :development, :test do
  gem "brakeman", require: false
  gem "bullet"
  gem "bundler-audit", require: false
  gem "factory_bot_rails"
  gem "i18n-tasks", "1.2.1", require: false
  gem "faker", "~> 3.1"
  gem "flay", "2.14.5", require: false
  gem "listen", "~> 3.7"
  gem "mutant", "0.17.1", require: false
  gem "mutant-rspec", "0.17.1", require: false
  gem "rspec-json_expectations"
  gem "rspec-rails", "~> 8.0"
  gem "ruby_audit", require: false
  gem "simplecov", "~> 1.3.3"
  gem "debug"
end

group :development do
  gem "erb_lint", require: false
  gem "letter_opener_web"
  gem "rubocop-rails"
  gem "ruby-prof"
  gem "solargraph", require: false
  gem "solargraph-rails", require: false
  gem "web-console"
end

group :test do
  gem "capybara"
  gem "selenium-webdriver", "~> 4.0"
  gem "shoulda-matchers", "~> 7.0"
  gem "parallel_tests"
  gem "test-prof"
  gem "webmock"
  gem "axe-core-rspec", "4.14.0"
end
