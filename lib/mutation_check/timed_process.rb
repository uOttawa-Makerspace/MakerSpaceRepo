# frozen_string_literal: true

module MutationCheck
  # Runs a command in its own process group with a time limit. At the limit it is interrupted, which makes mutant
  # stop and write what it has (mutant 0.17: mutation/runner.rb traps INT), and killed if it has not stopped after
  # `grace` seconds. What is still in its group when it ends is killed; a process that started a group of its own
  # (chromedriver, when a browser spec was running) is not.
  class TimedProcess
    attr_reader :status

    def initialize(command, log:, limit:, grace: 120)
      @command = command
      @log = log
      @limit = limit
      @grace = grace
      @stopped = false
    end

    def stopped?
      @stopped
    end

    def run
      @pid = Process.spawn(*@command, out: @log, err: [ :child, :out ], pgroup: true)
      @waiter = Process.detach(@pid)
      interrupt unless @waiter.join(@limit)
      @status = @waiter.value
      self
    ensure
      kill_group if @pid
    end

    private

    def interrupt
      @stopped = true
      Process.kill(:INT, @pid)
      kill_group unless @waiter.join(@grace)
    end

    def kill_group
      Process.kill(:KILL, -@pid)
    rescue Errno::ESRCH
      # nothing of the group is left
    end
  end
end
