# frozen_string_literal: true

# Capybara 3.40.0 ends ChromeDriver#reset! by clearing cookies and local
# storage for every site at once: CDP Storage.clearDataForOrigin with origin
# "*". Chromium 158 rejects that ("invalid argument: * is not a valid URL"),
# so every browser example errored in teardown.
#
# This is upstream's fix (teamcapybara/capybara 0a1a87bb, "Clear storage in
# reset! on Chrome 158+, which rejects the '*' origin"), not yet in a release:
# keep the "*" call where the browser accepts it; when it is rejected, clear
# all cookies with Network.clearBrowserCookies and the local storage of the
# page being reset. Delete this file once a Capybara release includes it.
unless Capybara::VERSION == "3.40.0"
  raise "spec/support/chrome_storage_clear.rb backports a fix onto Capybara 3.40.0 " \
        "(found #{Capybara::VERSION}): delete it if this release clears storage on Chrome 158+, " \
        "otherwise check it still matches ChromeDriver#reset!."
end

module ChromeStorageClearOnChrome158
  # Capybara 3.40.0's ChromeDriver#reset!, plus reading the page's origin
  # before leaving it.
  def reset! # rubocop:disable Metrics/AbcSize -- kept identical to upstream so it is easy to delete
    return unless @browser

    switch_to_window(window_handles.first)
    window_handles.slice(1..).each { |win| close_window(win) }
    return super if chromedriver_version < 73

    timer = Capybara::Helpers.timer(expire_in: 10)
    begin
      origin = current_origin
      clear_storage unless uniform_storage_clear?
      @browser.navigate.to("about:blank")
      wait_for_empty_page(timer)
    rescue *unhandled_alert_errors
      accept_unhandled_reset_alert
      retry
    end

    clear_browser_data(origin)
  end

  private

  def clear_browser_data(origin)
    execute_cdp("Storage.clearDataForOrigin", origin: "*", storageTypes: storage_types_to_clear)
  rescue Selenium::WebDriver::Error::InvalidArgumentError
    execute_cdp("Network.clearBrowserCookies")
    return unless origin && clear_all_storage?

    execute_cdp("Storage.clearDataForOrigin", origin:, storageTypes: "local_storage")
  end

  def current_origin
    origin = Addressable::URI.parse(current_url)&.origin
    origin if origin&.start_with?("http")
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageClearOnChrome158)
