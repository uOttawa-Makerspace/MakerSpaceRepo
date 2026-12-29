# frozen_string_literal: true

# For non-transactional examples. while_another_writes runs the block while another database session holds a write
# it has not committed, and lets that session commit once something waits for its lock: what two requests sent at
# the same moment do. The block still reads the rows as they were before the write. Returns the block's value; the
# example fails when nothing waited, as the two then did not meet.
module HeldWrite
  def while_another_writes(write, &)
    expect_another_write(write, waited_for: true, &)
  end

  # Runs the block while another database session holds a row the way a foreign key check does: a row that only
  # refers to it is being written. The block must not wait for that.
  def while_another_refers_to(record, &)
    refer = -> { record.class.where(id: record.id).lock("FOR KEY SHARE").load }
    expect_another_write(refer, waited_for: false, &)
  end

  # Runs the block while another database session holds this row, one the block has no use for: it must not wait.
  def while_another_holds(record, &)
    hold = -> { record.class.where(id: record.id).lock.load }
    expect_another_write(hold, waited_for: false, &)
  end

  private

  def expect_another_write(write, waited_for:)
    release = Queue.new
    finished = Queue.new
    begin
      writer = hold_write(write, release)
      watcher = race_thread { release_once_waited_for(release, finished) }
      result = yield
      finished.close
      expect(watcher.value).to eq(waited_for)
      result
    ensure
      finished.close
      release << true
      [writer, watcher].compact.each(&:join)
    end
  end

  def hold_write(write, release)
    written = Queue.new
    writer = race_thread do
      ActiveRecord::Base.transaction do
        write.call
        written << true
        ThreadPause.park(release)
      end
    end
    ThreadPause.await(written, "the other writer")
    writer
  end

  # True when something waited for a lock before the block ended and the deadline; the writer is released either way.
  def release_once_waited_for(release, finished)
    deadline = Time.current + ThreadPause::AWAIT_TIMEOUT
    Thread.pass until (waited = lock_waits.positive?) || finished.closed? || Time.current > deadline
    release << true
    waited
  end

  def lock_waits
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end
end

RSpec.configure do |config|
  config.include HeldWrite
end
