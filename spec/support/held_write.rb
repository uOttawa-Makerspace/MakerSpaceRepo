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
      writer, session = hold_write(write, release)
      watcher = race_thread { release_once_waited_for(session, release, finished) }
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

  # The id of this thread's database session.
  def database_session = ActiveRecord::Base.connection.select_value("SELECT pg_backend_pid()")

  # The thread that holds the write, and the id of its database session.
  def hold_write(write, release)
    written = Queue.new
    writer = race_thread do
      ActiveRecord::Base.transaction do
        write.call
        written << database_session
        ThreadPause.park(release)
      end
    end
    [writer, ThreadPause.await(written, "the other writer")]
  end

  # True when something waited for the writer's session before the block ended and the deadline; the writer is released
  # either way.
  def release_once_waited_for(session, release, finished)
    deadline = Time.current + ThreadPause::AWAIT_TIMEOUT
    Thread.pass until (waited = waited_for?(session)) || finished.closed? || Time.current > deadline
    release << true
    waited
  end

  # Only a wait for that session counts: others in the database say nothing about the held row.
  def waited_for?(session)
    ActiveRecord::Base.connection.select_value(
      "SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE datname = current_database() " \
      "AND #{session} = ANY(pg_blocking_pids(pid)))"
    )
  end
end

RSpec.configure do |config|
  config.include HeldWrite
end
