# frozen_string_literal: true

require "rails_helper"

# A browser start can fail: chromedriver may not answer within Selenium's start
# timeout, or Chrome may not start. Each example runs in a session of its own,
# so the worker's shared browser is untouched.
RSpec.describe "Browser start failures", type: :system, skip_bullet: true do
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
      held_port = bind_lowest_free_port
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

  def kill(pid_file)
    Process.kill("KILL", pid_file.read.to_i) if pid_file.exist?
  rescue Errno::ESRCH
    nil
  end

  # Binds the lowest port from chromedriver's default upward that is free on
  # 127.0.0.1. Binding is the check, so no other process can take the port
  # between finding it and holding it.
  def bind_lowest_free_port
    (Selenium::WebDriver::Chrome::Service::DEFAULT_PORT..).each do |port|
      return TCPServer.new("127.0.0.1", port)
    rescue Errno::EADDRINUSE
      next
    end
  end
end
