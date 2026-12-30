# frozen_string_literal: true

require "rails_helper"

RSpec.describe HeldWrite do
  self.use_transactional_tests = false

  before { mark_ids(User) }
  let!(:member) { create(:user) }
  after { delete_created_since_mark(User) }

  def advisory_lock = ActiveRecord::Base.connection.execute("SELECT pg_advisory_xact_lock(1)")

  def waiting_sessions
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND NOT granted AND " \
      "database = (SELECT oid FROM pg_database WHERE datname = current_database())"
    )
  end

  def await_the_wait_of(waiter)
    deadline = Time.current + ThreadPause::AWAIT_TIMEOUT
    Thread.pass until (waiting = waiting_sessions.positive?) || !waiter.alive? || Time.current > deadline
    raise "the unrelated wait never started" unless waiting
  end

  # Two other sessions, one waiting for the other, on a lock that has nothing to do with the held row.
  def with_an_unrelated_wait
    release = Queue.new
    threads = [hold_write(-> { advisory_lock }, release).first]
    begin
      threads << race_thread { ActiveRecord::Base.transaction { advisory_lock } }
      await_the_wait_of(threads.last)
      yield
    ensure
      release << true
      threads.each(&:join)
    end
  end

  def slow_read = ActiveRecord::Base.connection.execute("SELECT pg_sleep(0.2)")

  it "does not take another session's wait for a wait on the held row" do
    with_an_unrelated_wait do
      while_another_refers_to(member) { slow_read }
    end
  end

  it "fails when a block that must meet the held row does not wait for it, whatever else waits" do
    other = -> { User.where(id: member.id).lock.load }

    with_an_unrelated_wait do
      expect { while_another_writes(other) { slow_read } }.to raise_error(RSpec::Expectations::ExpectationNotMetError)
    end
  end

  it "sees the block wait for the held row" do
    expect { while_another_holds(member) { User.where(id: member.id).lock.load } }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError)
  end
end
