# frozen_string_literal: true

# A concurrency spec runs each competing side on its own thread with its own pooled connection (a
# separate database session, so row locks really compete). Start those threads with these helpers.
# The block gets a connection from the pool, and the pool takes it back when the block ends, even
# when code inside asked for `ActiveRecord::Base.connection`, which on its own keeps the connection
# leased to the thread after the thread has finished. Join every thread (`value` or `join`) before
# the example ends: the committed rows guard fails an example that leaves a pooled connection
# leased to any thread but the example's own. Whatever the example does, those threads are waited
# for before its `after` hooks run, so a failing example's cleanup cannot race a thread still writing.
module RaceThread
  def self.with_own_connection(&)
    ActiveRecord::Base.connection_pool.with_connection(prevent_permanent_checkout: true, &)
  end

  # True when the running example started threads and every one of them has finished, so none is
  # left that could still signal the main thread (ThreadPause.await).
  def self.all_finished?
    entries = Thread.current[:race_threads]
    entries.present? && entries.all? { |finished, _thread| finished.closed? }
  end

  # The thread's value is the block's result; an error raised in the block is raised again by
  # `value` (and `join`).
  def race_thread(&block)
    start_race_thread { RaceThread.with_own_connection(&block) }
  end

  # The thread's value is the block's result, or the StandardError the block raised, for races
  # where one side is expected to lose with an error.
  def in_thread(&block)
    start_race_thread do
      RaceThread.with_own_connection(&block)
    rescue StandardError => e
      e
    end
  end

  # Waits for every thread started with `race_thread` or `in_thread` in this example to finish. It runs
  # before the example's own `after` hooks, so when the example body fails with a thread still
  # parked or working, the thread's late writes land before the cleanup and not after it. Threads
  # parked with ThreadPause.park are released first: a body that failed before releasing them
  # would otherwise keep them, and the rows they hold, until their park times out.
  # All threads share one deadline. A thread still running when it passes is killed and joined, so it
  # cannot write after the cleanup, and the example fails naming its location.
  def settle_race_threads(timeout = ThreadPause::LOCK_TIMEOUT)
    ThreadPause.release_all
    entries = @race_threads || []
    Thread.current[:race_threads] = nil
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    entries.each do |finished, _thread|
      finished.pop(timeout: [deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max)
    end
    running = entries.reject { |finished, _thread| finished.closed? }.map(&:last)
    return if running.empty?

    running.each { |thread| thread.kill.join }
    raise "race thread still running after #{timeout} s (#{RSpec.current_example&.location})"
  end

  private

  # `finished` is closed when the thread ends, whatever the block did.
  def start_race_thread
    finished = Queue.new
    settle_race_threads_first
    thread = Thread.new do
      yield
    ensure
      finished.close
    end
    (@race_threads ||= []) << [finished, thread]
    Thread.current[:race_threads] = @race_threads
    thread
  end

  # A hook added to the example's group while it runs is the last one declared, so it runs before the
  # group's own `after` hooks. It stays for the group's later examples, where it has nothing to wait for.
  def settle_race_threads_first
    group = self.class
    return if group.instance_variable_defined?(:@settles_race_threads)

    group.instance_variable_set(:@settles_race_threads, true)
    group.after { settle_race_threads }
  end
end

RSpec.configure do |config|
  config.include RaceThread
  # Each example starts with no threads of its own and nothing released.
  config.before do
    Thread.current[:race_threads] = nil
    ThreadPause.reset
  end
end
