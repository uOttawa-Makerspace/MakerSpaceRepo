# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see rfid_link_concurrency_spec).
# RfidTap locks the card owner's row for the toggle, so two taps of one user run one after the
# other: the second sees the session the first opened instead of opening another.
RSpec.describe RfidTap, "under concurrency", type: :model do
  self.use_transactional_tests = false

  let!(:space) { create(:space) }
  let!(:owner) { create(:user, :regular_user) }
  let!(:rfid) { create(:rfid, user: owner) }

  after do
    TapBoxLog.where(user_id: owner.id).delete_all
    LabSession.where(user_id: owner.id).delete_all
    Rfid.where(id: rfid.id).delete_all
    User.unscoped.where(id: owner.id).delete_all
    Space.where(id: space.id).delete_all
  end

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  def tap_in(card = rfid) = described_class.call(card: card.card_number, space: space, mac_address: nil)

  # Holds the first thread that signs in, after it opened the session and before it commits.
  def pause_first_sign_in
    first = nil
    paused = Queue.new
    resume = Queue.new
    allow(LabSession).to receive(:sign_in).and_wrap_original do |original, *args, **kwargs|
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

  def wait_for_a_lock_or_the_end_of(thread)
    deadline = Time.current + 5
    Thread.pass until blocked_backends.positive? || !thread.alive? || Time.current > deadline
  end

  # Thread 1 parks inside the toggle. Thread 2 then does what the block says. Returns whether it
  # waited for a lock, then both results.
  def while_the_first_tap_is_signing_in(&second)
    set_first, paused, resume = pause_first_sign_in
    one = in_thread do
      set_first.call(Thread.current)
      tap_in
    end
    ThreadPause.await(paused)
    two = in_thread(&second)
    wait_for_a_lock_or_the_end_of(two)
    waited = blocked_backends.positive?
    resume << true
    [waited, [one.value, two.value]]
  end

  # With RfidTap's user lock the second tap finds the session the first opened (a repeat). Without
  # it, it sees no session and takes the sign-in path too: LabSession.sign_in's own user lock still
  # keeps one session, so only the second sign-in row shows the difference.
  it "two simultaneous taps of one card open one session and record one sign in" do
    waited, results = while_the_first_tap_is_signing_in { tap_in }

    expect(waited).to be(true)
    expect(results.grep(StandardError)).to be_empty
    expect(results.map(&:outcome)).to eq(%i[sign_in sign_in])
    expect(LabSession.where(user_id: owner.id).active.count).to eq(1)
    expect(LabSession.where(user_id: owner.id).count).to eq(1)
    expect(TapBoxLog.where(user_id: owner.id, event_type: TapBoxLog::SIGN_IN).count).to eq(1)
  end

  it "two simultaneous taps of one user's two cards open one session and record one sign in" do
    second_card = create(:rfid, user: owner)
    waited, results = while_the_first_tap_is_signing_in { tap_in(second_card) }

    expect(waited).to be(true)
    expect(results.grep(StandardError)).to be_empty
    expect(LabSession.where(user_id: owner.id).count).to eq(1)
    expect(TapBoxLog.where(user_id: owner.id, event_type: TapBoxLog::SIGN_IN).count).to eq(1)
  ensure
    Rfid.where(id: second_card&.id).delete_all
  end
end
