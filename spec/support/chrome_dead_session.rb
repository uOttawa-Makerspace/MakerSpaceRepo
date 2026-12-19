# frozen_string_literal: true

require_relative "chrome_storage_clear"

# One Chrome session is reused by every system example of a worker. When its
# tab crashes, or WebDriver reports the session as invalid or gone, the session
# is dead for good: every command answers "tab crashed" or "invalid session
# id". Capybara's reset! raised in the teardown of every following example, and
# nothing replaced the session, so one crash failed the rest of the worker's
# browser examples.
#
# A dead session found while resetting is quit and dropped, so the driver starts
# a fresh browser on its next use, and the original error is raised again: the
# example that was running fails once, the following ones do not.
#
# Not covered: the chromedriver process itself dying (connection errors).
module ChromeDeadSessionRecovery
  # chromedriver may wrap it: "unknown error: session deleted because of page crash\nfrom tab crashed"
  CRASHED = /tab crashed/

  def reset!
    super
  rescue Selenium::WebDriver::Error::WebDriverError => e
    raise unless dead_session?(e)

    begin
      quit
    ensure
      raise e
    end
  end

  private

  def dead_session?(error)
    error.is_a?(Selenium::WebDriver::Error::InvalidSessionIdError) ||
      error.is_a?(Selenium::WebDriver::Error::NoSuchDriverError) ||
      error.message.match?(CRASHED)
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeDeadSessionRecovery)
