# frozen_string_literal: true

require "rails_helper"

# A browser start can fail: chromedriver may not answer within Selenium's start
# timeout, or Chrome may not start. Each example runs in a session of its own,
# so the worker's shared browser is untouched.
RSpec.describe "Browser start failures", type: :system, skip_bullet: true do
  include ChromedriverPortHold

  around do |example|
    Dir.mktmpdir("browser-start") do |dir|
      @dir = Pathname(dir)
      example.run
    end
  end

  # Selenium starts chromedriver, then waits for it to answer. Without stopping
  # it when that wait times out, it keeps running and later takes the port it
  # was given, which the next chromedriver may already use.
  it "stops a chromedriver that did not answer in time", js: true do
    stub_const("Selenium::WebDriver::ServiceManager::START_TIMEOUT", 1)
    pid_file = @dir.join("pid")
    using_session(:silent_chromedriver) do
      page.driver.options[:service].executable_path =
        script("chromedriver", "echo $$ > #{pid_file}", "exec sleep 60")

      expect { visit "/" }.to raise_error(Selenium::WebDriver::Error::WebDriverError, /unable to connect/)

      expect(running?(pid_file.read.to_i)).to be(false)
    ensure
      kill(pid_file)
      page.driver.quit
    end
  end

  # The first start fails after its session request reached chromedriver. Holding
  # the lowest free port meanwhile, then freeing it, makes the next chromedriver
  # take a lower port than the stopped one. Without a client per browser, the
  # next visit fails with "Connection refused" on the stopped chromedriver's port.
  it "starts the next browser on its own chromedriver after a failed start", js: true do
    using_session(:chrome_failed_to_start) do
      chrome = page.driver.options[:options]
      real_binary = chrome.binary
      chrome.binary = script("chrome", "exit 1")
      held_port = hold_lowest_free_port
      begin
        expect { visit "/" }.to raise_error(Selenium::WebDriver::Error::SessionNotCreatedError)
      ensure
        held_port.close
        chrome.binary = real_binary
      end

      visit "/"
      expect(page.evaluate_script("1 + 1")).to eq(2)
    ensure
      page.driver.quit
    end
  end

  # A port held while another worker's chromedriver starts can be the one that
  # chromedriver was given; it then fails to bind and its start times out. Here
  # the example holds Selenium's start lock, as a starting chromedriver does.
  it "holds a port only while no chromedriver is starting" do
    start_lock = Selenium::WebDriver::SocketLock.new(
      Selenium::WebDriver::Chrome::Service::DEFAULT_PORT - 1, Selenium::WebDriver::ServiceManager::SOCKET_LOCK_TIMEOUT
    )
    stub_const("Selenium::WebDriver::ServiceManager::SOCKET_LOCK_TIMEOUT", 0)

    start_lock.locked do
      expect { hold_lowest_free_port&.close }
        .to raise_error(Selenium::WebDriver::Error::WebDriverError, /unable to bind to locking port/)
    end
  end

  def script(name, *lines)
    @dir.join(name).tap do |path|
      path.write(["#!/bin/sh", *lines, ""].join("\n"))
      path.chmod(0o755)
    end.to_s
  end

  def running?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  # Kills the process the pid file names. An empty or missing file names none:
  # pid 0 would signal this process's whole group.
  def kill(pid_file)
    pid = pid_file.exist? ? pid_file.read.to_i : 0
    Process.kill("KILL", pid) if pid.positive?
  rescue Errno::ESRCH
    nil
  end
end
