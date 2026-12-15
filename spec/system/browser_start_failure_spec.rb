# frozen_string_literal: true

require "rails_helper"

# A browser start can fail: chromedriver may not answer within Selenium's start
# timeout. Each example runs in a session of its own, so the worker's shared
# browser is untouched.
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
end
