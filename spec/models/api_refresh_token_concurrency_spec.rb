# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleavings (no sleeps for ordering:
# the main thread waits until Postgres reports the other backend blocked on a lock).
RSpec.describe ApiRefreshToken, "concurrency", type: :model,
                                 mutant_expression: ["ApiRefreshToken", "ApiRefreshToken#rotate!",
                                                     "ApiRefreshToken.lock_family!", "ApiRefreshToken.revoke_family!",
                                                     "ApiRefreshToken.revoke_all_for!"] do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(ApiRefreshToken, User) }
  let!(:user) { create(:user) }

  after { delete_created_since_mark(ApiRefreshToken, User) }

  # Returns once +waiter+ is blocked on a lock; a waiter that finished instead fails the example at once.
  def wait_until_blocked_on_lock(waiter, timeout: 5)
    deadline = Time.current + timeout
    loop do
      blocked = ActiveRecord::Base.connection.select_value(
        "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
      ).to_i
      return if blocked.positive?
      raise "no backend became blocked" if Time.current > deadline || !waiter.alive?

      Thread.pass
    end
  end

  it "logout racing a rotation cannot leave the successor live" do
    token = described_class.issue!(user)
    paused = Queue.new
    resume = Queue.new
    # Rotation A: holds T's lock and pauses right before inserting the successor.
    allow(described_class).to receive(:issue!).and_wrap_original do |original, *args, **kwargs|
      paused << true
      ThreadPause.park(resume)
      original.call(*args, **kwargs)
    end

    rotation = in_thread { described_class.find(token.id).rotate! }
    ThreadPause.await(paused)
    logout = in_thread { described_class.revoke_family!(token.family_id) }
    wait_until_blocked_on_lock(logout)
    resume << true

    [rotation, logout].each { |t| expect(t.value).not_to be_a(StandardError) }
    expect(described_class.where(family_id: token.family_id, revoked_at: nil)).to be_empty
  end

  it "revoke_all_for! racing a rotation cannot leave the successor live (deactivation, password change)" do
    token = described_class.issue!(user)
    other = described_class.issue!(user) # a second family of the same user
    paused = Queue.new
    resume = Queue.new
    allow(described_class).to receive(:issue!).and_wrap_original do |original, *args, **kwargs|
      paused << true
      ThreadPause.park(resume)
      original.call(*args, **kwargs)
    end

    rotation = in_thread { described_class.find(token.id).rotate! }
    ThreadPause.await(paused)
    revoke = in_thread { described_class.revoke_all_for!(user.id) }
    wait_until_blocked_on_lock(revoke)
    resume << true

    [rotation, revoke].each { |t| expect(t.value).not_to be_a(StandardError) }
    expect(described_class.where(user_id: user.id, revoked_at: nil)).to be_empty
    expect(other.reload.revoked_at).to be_present
  end

  it "revoke_all_for! and revoke_family! on overlapping families do not deadlock" do
    a = described_class.issue!(user)
    b = described_class.issue!(user)
    threads = Array.new(6) do |i|
      in_thread { i.even? ? described_class.revoke_all_for!(user.id) : described_class.revoke_family!([a, b][i % 2].family_id) }
    end
    threads.each { |t| expect(t.value).not_to be_a(StandardError) }
    expect(described_class.where(user_id: user.id, revoked_at: nil)).to be_empty
  end
end
