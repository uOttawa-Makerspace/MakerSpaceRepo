# frozen_string_literal: true

require "rails_helper"

# A Chrome tab can die (renderer crash). Resetting the dead session fails the
# example that was running, and the examples after it get a fresh browser.
RSpec.describe "Browser recovery after a tab crash", type: :system, order: :defined, skip_bullet: true do
  include ChromedriverPortHold

  it "reports the crash on reset and then works on a fresh session", js: true do
    visit "/"
    expect(page).to have_css("body")

    expect { page.driver.browser.navigate.to("chrome://crash") }
      .to raise_error(Selenium::WebDriver::Error::WebDriverError, ChromeDeadSessionRecovery::CRASHED)
    expect { page.driver.reset! }
      .to raise_error(Selenium::WebDriver::Error::WebDriverError, ChromeDeadSessionRecovery::CRASHED)

    visit "/"
    expect(page).to have_css("body")
    expect(page.evaluate_script("1 + 1")).to eq(2)
  end

  # Each new browser gets a new chromedriver on the lowest free port, which is
  # not always the port of the one it replaces (other workers start and stop
  # theirs). In a session of its own, holding the lowest free port while the
  # first chromedriver starts, then freeing it, makes the replacement take a
  # lower port than the stopped one. Without a client per browser, the visit
  # after the reset fails with "Connection refused" on the stopped
  # chromedriver's port.
  it "starts the fresh session on the replacement chromedriver's port", js: true do
    using_session(:replaced_chromedriver) do
      held_port = hold_lowest_free_port
      begin
        visit "/"
      ensure
        held_port.close
      end

      expect { page.driver.browser.navigate.to("chrome://crash") }
        .to raise_error(Selenium::WebDriver::Error::WebDriverError, ChromeDeadSessionRecovery::CRASHED)
      expect { page.driver.reset! }
        .to raise_error(Selenium::WebDriver::Error::WebDriverError, ChromeDeadSessionRecovery::CRASHED)

      visit "/"
      expect(page.evaluate_script("1 + 1")).to eq(2)
    ensure
      page.driver.quit
    end
  end

  it "runs the next example on a working browser", js: true do
    visit "/"
    expect(page.evaluate_script("1 + 1")).to eq(2)
  end
end
