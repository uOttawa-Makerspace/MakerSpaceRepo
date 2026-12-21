# frozen_string_literal: true

# The concurrency specs park one thread (holding a row lock) on a Queue while the main thread
# runs the competing request, then release it. Both ends of that hand-off must end soon when the
# example goes wrong, so that its cleanup runs and nothing it committed stays behind:
#   * the main thread waits for the park with `ThreadPause.await`. It fails at once when every
#     thread the example started (in_thread, race_thread) has finished without signalling, since
#     none is left to signal, and otherwise after AWAIT_TIMEOUT;
#   * the parked thread waits with `ThreadPause.park(queue)`. When the example ends, before its
#     `after` hooks, every parked thread is released (RaceThread#settle_race_threads), so a main
#     thread that raised before releasing it cannot leave the thread, and its row lock, parked.
#     PARKED_TIMEOUT bounds the park for threads the example did not start with in_thread.
module ThreadPause
  # Order matters: the main thread gives up first (AWAIT), then a parked thread releases its lock
  # by itself (PARKED), and only then does the cleanup's lock wait (LOCK_TIMEOUT, the lock_timeout
  # every test connection starts with in config/database.yml) run out. A cleanup that gave up
  # before the parked thread let go would skip its deletes and leak rows into later examples.
  AWAIT_TIMEOUT = 10
  PARKED_TIMEOUT = 15
  LOCK_TIMEOUT = 20
  # How often a waiting main thread checks whether any thread is left to signal.
  POLL_INTERVAL = 0.05

  @parked = []
  @released = false
  @lock = Mutex.new

  def self.await_all(queue, count, what = "the parked threads")
    count.times { await(queue, what) }
  end

  def self.await(queue, what = "the parked thread")
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + AWAIT_TIMEOUT
    loop do
      signal = queue.pop(timeout: POLL_INTERVAL)
      return signal unless signal.nil?
      raise "#{what} did not signal: every thread of the example has finished" if RaceThread.all_finished? && queue.empty?
      raise "#{what} did not signal within #{AWAIT_TIMEOUT}s" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    end
  end

  # Waits until the main thread pushes to +queue+, or until the example ends.
  def self.park(queue)
    @lock.synchronize do
      return nil if @released

      @parked << queue
    end
    queue.pop(timeout: PARKED_TIMEOUT)
  end

  # Lets every parked thread go on, and any thread that parks later, until `reset`.
  def self.release_all
    @lock.synchronize do
      @released = true
      @parked.each(&:close)
    end
  end

  def self.reset
    @lock.synchronize do
      @released = false
      @parked = []
    end
  end
end
