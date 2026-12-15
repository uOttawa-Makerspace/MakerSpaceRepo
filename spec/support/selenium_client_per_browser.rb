# frozen_string_literal: true

# Capybara 3.40.0 builds one HTTP client for a driver (options[:http_client])
# and hands it to every browser that driver starts. The client opens its
# connection once, to the chromedriver port it saw first, and keeps that
# connection's host and port: the replacement browser's chromedriver URL is
# set on the client but never reaches the open connection. When the
# replacement chromedriver takes a different port (the lowest free one, which
# other workers' chromedrivers move around), the new session request goes to
# the old, stopped chromedriver and fails with "Connection refused".
#
# Quitting the browser, or failing to start one, also drops its client, so the
# next browser builds its own, connected to its own chromedriver. A start that
# fails after its session request (Chrome did not start) has already opened the
# connection to a chromedriver that Selenium then stops.
module SeleniumClientPerBrowser
  def browser
    super
  rescue StandardError
    options.delete(:http_client)
    raise
  end

  def quit
    super
  ensure
    options.delete(:http_client)
  end
end

Capybara::Selenium::Driver.prepend(SeleniumClientPerBrowser)
