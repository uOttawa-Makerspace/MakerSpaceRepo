# frozen_string_literal: true

# Some browser specs make a chromedriver take a chosen port by holding the
# lowest free one while it starts. Selenium starts a chromedriver under a lock
# shared by every worker (a socket on the port below chromedriver's default):
# it finds a free port, starts chromedriver there and waits for it to answer.
# A port taken outside that lock can be the one another worker's chromedriver
# was just given: that chromedriver fails to bind ("bind() failed: Address in
# use"), the held socket accepts the start check without answering, and the
# start fails after Selenium's 20 second timeout.
#
# Holding a port takes the same lock, so it never lands between another
# worker's choice of port and its chromedriver binding it.
module ChromedriverPortHold
  # Binds and returns the lowest port from chromedriver's default upward that
  # is free on 127.0.0.1. Binding is the check, so no other process can take
  # the port between finding it and holding it.
  def hold_lowest_free_port
    chromedriver_start_lock.locked do
      (Selenium::WebDriver::Chrome::Service::DEFAULT_PORT..).each do |port|
        break TCPServer.new("127.0.0.1", port)
      rescue Errno::EADDRINUSE
        next
      end
    end
  end

  private

  # The lock Selenium::WebDriver::ServiceManager#start takes for a service on
  # chromedriver's default port.
  def chromedriver_start_lock
    Selenium::WebDriver::SocketLock.new(
      Selenium::WebDriver::Chrome::Service::DEFAULT_PORT - 1,
      Selenium::WebDriver::ServiceManager::SOCKET_LOCK_TIMEOUT
    )
  end
end
