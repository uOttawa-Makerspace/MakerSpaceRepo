# System (browser) test configuration.
# Provides look-and-feel characterization tests: pin that pages keep rendering
# the same after refactors (Bootstrap structure, navigation, key UI regions).
# Runs headless chromium inside the devcontainer (apk package `chromium`,
# which ships its own matching chromedriver on Alpine 3.24).

Capybara.javascript_driver = :headless_chrome
# Puma, sending the server clock in the Date header (spec/support/server_date_header.rb).
Capybara.register_server(:puma_with_server_date) do |app, port, host, **options|
  Capybara.servers[:puma].call(ServerDateHeader.new(app), port, host, **options)
end
Capybara.server = :puma_with_server_date, { Silent: true }
Capybara.default_max_wait_time = 5
Capybara.save_path = Rails.root.join("tmp", "capybara")

# The browser is reused across examples, so an example that resizes it must not
# leave the next one a narrower window (the navbar collapses below 1600px).
SYSTEM_WINDOW_SIZE = [1600, 1000].freeze

# Chrome sometimes answers "Node with given id does not belong to the document"
# (an UnknownError) when Turbo swaps the page between Capybara finding and
# using an element under CPU load. Treat it like a stale element so Capybara
# re-finds it within the normal wait instead of failing the example.
class RetryingSeleniumDriver < Capybara::Selenium::Driver
  def invalid_element_errors
    super + [Selenium::WebDriver::Error::UnknownError]
  end
end

# One chromedriver log per parallel worker, so a chromedriver that vanishes
# mid-run leaves its last lines behind. Appended across driver restarts within
# a run (the crash-recovery restart keeps the earlier lines) and emptied once
# at suite start. CHROMEDRIVER_LOG_LEVEL overrides the level.
CHROMEDRIVER_LOG = Rails.root.join("tmp", "chromedriver", "worker-#{ENV['TEST_ENV_NUMBER'].presence || 1}.log")

RSpec.configure do |config|
  config.before(:suite) do
    FileUtils.mkdir_p(CHROMEDRIVER_LOG.dirname)
    File.write(CHROMEDRIVER_LOG, "")
  end
end

Capybara.register_driver :headless_chrome do |app|
  # The devcontainer ships Alpine's /usr/bin/chromedriver; anywhere else (CI)
  # set CHROMEDRIVER_PATH, or let Selenium Manager find/download a matching one.
  chromedriver = ENV.fetch("CHROMEDRIVER_PATH", "/usr/bin/chromedriver")
  Selenium::WebDriver::Chrome::Service.driver_path = chromedriver if File.exist?(chromedriver)

  options = Selenium::WebDriver::Chrome::Options.new
  options.binary = ENV["CHROME_BIN"] if ENV["CHROME_BIN"].to_s != ""
  options.add_argument("--headless=new")
  options.add_argument("--no-sandbox")
  options.add_argument("--disable-gpu")
  options.add_argument("--disable-dev-shm-usage")
  options.add_argument("--window-size=#{SYSTEM_WINDOW_SIZE.join(',')}")
  # Hermetic browser: WebMock only guards Ruby HTTP, Chrome would otherwise
  # reach the real internet (Cloudflare Turnstile, CDNs, fonts). Everything
  # except the local Capybara server fails DNS, so results do not depend on
  # network access; the resulting console errors are allowlisted.
  options.add_argument("--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost, EXCLUDE 127.0.0.1")
  # Capture console output so JsErrorCheck (below) can fail examples on SEVERE
  # entries. Selenium 4.48 + chromedriver: the legacy goog:loggingPrefs
  # capability works and `driver.logs.get(:browser)` returns the entries.
  options.add_option("goog:loggingPrefs", { browser: "ALL" })

  service = Selenium::WebDriver::Chrome::Service.new(
    args: [
      "--log-path=#{CHROMEDRIVER_LOG}", "--append-log", "--readable-timestamp",
      "--log-level=#{ENV.fetch('CHROMEDRIVER_LOG_LEVEL', 'INFO')}"
    ]
  )

  RetryingSeleniumDriver.new(app, browser: :chrome, options:, service:)
end

# Rails system specs bind the driver per example via driven_by; the
# ActionDispatch::SystemTestCase class-level call is not honoured by
# rspec-rails 8 — use a hook so every system spec gets our chromium config.
RSpec.configure do |config|
  config.before(:each, type: :system) do
    driven_by :headless_chrome, screen_size: SYSTEM_WINDOW_SIZE
  end

  # Fail on SEVERE browser console entries unless allowlisted
  # (spec/support/js_error_allowlist.rb). Opt out with `js_errors: :allow` on an
  # example that deliberately triggers an error.
  config.after(:each, type: :system) do |example|
    # Always drain: the Chrome session is reused across examples, so skipped
    # entries would otherwise leak into the next example. collect leaves the
    # page first, so a request or timer still running on it cannot log later.
    errors = JsErrorCheck.collect(page, leave_page: true)
    page.current_window.resize_to(*SYSTEM_WINDOW_SIZE) if page.current_window.size != SYSTEM_WINDOW_SIZE
    next if example.metadata[:js_errors] == :allow
    next unless example.exception.nil?

    unless errors.empty?
      raise "Unallowlisted SEVERE browser console errors:\n" + errors.map { |e| "  [#{e[:path]}] #{e[:message]}" }.join("\n")
    end
  end

  # JS_COVERAGE=1 only: keep window.__coverage__ across full page loads and
  # write it out after each example (spec/support/js_coverage.rb).
  if JsCoverage.enabled?
    config.before(:each, type: :system) { JsCoverage.install(page) }
    config.after(:each, type: :system) { JsCoverage.flush(page) }
  end

  # Save screenshots + page HTML on failure as CI artifacts (doc 9.5).
  config.after(:each, type: :system) do |example|
    if example&.exception
      name = example.metadata[:full_description].gsub(/[^a-z0-9]+/i, "_").truncate(120)
      begin
        page.save_screenshot(Capybara.save_path.join("#{name}.png"))
        page.save_page(Capybara.save_path.join("#{name}.html"))
      rescue StandardError
        nil
      end
    end
  end
end
