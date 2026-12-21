# frozen_string_literal: true

# Selenium 4.53.0 starts chromedriver, then waits up to START_TIMEOUT (20 s)
# for it to answer. When it does not, the start raises before the driver holds
# the service, so nothing stops that chromedriver: it keeps running until the
# worker exits and, once it gets going, takes the port it was given, which the
# next chromedriver may already be using ("bind() failed: Address in use").
#
# A start that fails stops the chromedriver it started, as Selenium already does
# when the session request after a successful start fails.
module ChromedriverStopOnFailedStart
  def start
    super
  rescue Selenium::WebDriver::Error::WebDriverError
    stop
    raise
  end
end

Selenium::WebDriver::ServiceManager.prepend(ChromedriverStopOnFailedStart)
