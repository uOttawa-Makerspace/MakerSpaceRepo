# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see rfid_tap_concurrency_spec).
RSpec.describe LabSession, "sign in under concurrency", type: :model do
  self.use_transactional_tests = false

  let!(:space) { create(:space) }
  let!(:other_space) { create(:space) }
  let!(:user) { create(:user, :regular_user) }

  after do
    LabSession.where(user_id: user.id).delete_all
    User.unscoped.where(id: user.id).delete_all
    Space.where(id: [space.id, other_space.id]).delete_all
  end

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  def expect_to_wait_for_a_lock(thread)
    deadline = Time.current + 5
    Thread.pass until blocked_backends.positive? || !thread.alive? || Time.current > deadline
    expect(blocked_backends).to be_positive
  end

  # Holds the first thread that signs in, after it created the session and before it commits.
  def pause_first_create
    first = nil
    paused = Queue.new
    resume = Queue.new
    allow(LabSession).to receive(:create!).and_wrap_original do |original, *args, **kwargs|
      created = original.call(*args, **kwargs)
      if Thread.current == first
        first = nil
        paused << true
        ThreadPause.park(resume)
      end
      created
    end
    [->(thread) { first = thread }, paused, resume]
  end

  # Thread 2 signs the same user in to +second+ while thread 1 is uncommitted. Returns both results, after
  # checking that thread 2 waited for a lock.
  def sign_in_while_the_first_is_uncommitted(second)
    set_first, paused, resume = pause_first_create
    one = in_thread do
      set_first.call(Thread.current)
      LabSession.sign_in(user, space)
    end
    ThreadPause.await(paused)
    two = in_thread { LabSession.sign_in(user, second) }
    expect_to_wait_for_a_lock(two)
    resume << true

    [one.value, two.value]
  end

  # With the user lock the second sign in waits and then finds the session; without it, it opens a second one.
  it "two simultaneous sign ins of one user open one session" do
    expect(sign_in_while_the_first_is_uncommitted(space)).to contain_exactly(true, false)
    expect(LabSession.where(user_id: user.id).count).to eq(1)
  end

  # Without the lock the second sign in would not see the first's uncommitted session, and both would run.
  it "two simultaneous sign ins of one user at two spaces leave one visit running" do
    expect(sign_in_while_the_first_is_uncommitted(other_space)).to eq([true, true])
    expect(LabSession.where(user_id: user.id).active.pluck(:space_id)).to eq([other_space.id])
  end
end
