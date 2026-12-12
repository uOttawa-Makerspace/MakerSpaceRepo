# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see rfid_link_concurrency_spec). Deleting and
# restoring accounts take a transaction advisory lock and then re-read the user under a row lock,
# so a second request for the same account finds the work done and does not repeat it.
RSpec.describe User, ".delete_account! under concurrency", type: :model do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(ActiveStorage::Attachment, ActiveStorage::Blob, Photo, Repository, User) }
  let!(:admin) { create(:user, :admin) }
  let!(:first) { create(:user, :regular_user) }
  let!(:second) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: first) }

  before { repo.users << [first, second] }

  # Plain deletes, never destroy: the cleanup must not run the account and repository code under test.
  after do
    delete_join_rows_since_mark(:repositories_users, :repository_id, Repository)
    delete_blobs_since_mark
    delete_created_since_mark(Photo, Repository, User)
  end

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # Thread 1 deletes the user and pauses inside the work. Thread 2 deletes the same user from a
  # copy loaded before: it waits for thread 1, then finds the user already deleted and returns
  # without repeating the handover or bumping the token version again.
  it "two concurrent deletes of one user do the work once" do
    one_thread = nil
    paused = Queue.new
    resume = Queue.new
    handovers = Queue.new
    allow(Repository).to receive(:release_owned_by!).and_wrap_original do |original, *args|
      handovers << true
      if Thread.current == one_thread
        one_thread = nil
        paused << true
        ThreadPause.park(resume)
      end
      original.call(*args)
    end
    version = first.token_version
    stale_copy = User.find(first.id)

    one = in_thread do
      one_thread = Thread.current
      User.delete_account!(User.find(first.id), actor: admin)
    end
    ThreadPause.await(paused)
    two = in_thread { User.delete_account!(stale_copy, actor: admin) }
    deadline = Time.current + 5
    Thread.pass until blocked_backends.positive? || !two.alive? || Time.current > deadline
    resume << true

    results = [one.value, two.value]
    expect(results.grep(StandardError)).to be_empty
    expect(results).to eq([true, false])
    expect(handovers.size).to eq(1)
    gone = User.unscoped.find(first.id)
    expect(gone.deleted).to be(true)
    expect(gone.token_version).to eq(version + 1)
    expect(Repository.find(repo.id).user_id).to eq(second.id)
  end

  # Deleting an account locks the user, then the repositories it owns and a candidate member for
  # each. Thread 1 deletes the first user and pauses with its locks held, before it hands anything
  # over; thread 2 deletes the second user meanwhile. Run together they would take those locks in
  # opposite orders and deadlock, so thread 2 waits for thread 1 to commit, then sees the first user
  # as deleted, and neither repository goes to a deleted member.
  context "with two co-members deleted at once" do
    let!(:third) { create(:user, :regular_user) }
    let!(:second_repo) { create(:repository, owner: second) }

    before do
      repo.users << third
      second_repo.users << [first, second, third]
    end

    # Runs before the outer cleanup: the third user owns both repositories by now.
    it "deletes both without a deadlock and hands both repositories to the remaining member" do
      one_thread = nil
      paused = Queue.new
      resume = Queue.new
      allow(Repository).to receive(:release_owned_by!).and_wrap_original do |original, *args|
        if Thread.current == one_thread
          one_thread = nil
          paused << true
          ThreadPause.park(resume)
        end
        original.call(*args)
      end

      one = in_thread do
        one_thread = Thread.current
        User.delete_account!(User.find(first.id), actor: admin)
      end
      ThreadPause.await(paused)
      two = in_thread { User.delete_account!(User.find(second.id), actor: admin) }
      deadline = Time.current + 5
      Thread.pass until blocked_backends.positive? || !two.alive? || Time.current > deadline
      resume << true

      results = [one.value, two.value]
      expect(results.grep(StandardError)).to be_empty
      expect(results).to eq([true, true])
      expect(User.unscoped.where(id: [first.id, second.id]).pluck(:deleted)).to eq([true, true])
      expect(Repository.where(id: [repo.id, second_repo.id]).pluck(:user_id)).to eq([third.id, third.id])
    end
  end

  it "two concurrent restores of one user do the work once" do
    first.update_columns(deleted: true)
    Repository.unscoped.where(id: repo.id).update_all(deleted: true)
    calls = Queue.new
    allow(Repository).to receive(:restore_hidden_for!).and_wrap_original do |original, *args|
      calls << true
      original.call(*args)
    end
    results = Array.new(2) { in_thread { User.restore_account!(User.unscoped.find(first.id)) } }.map(&:value)
    expect(results.grep(StandardError)).to be_empty
    expect(results.sort_by(&:to_s)).to eq([false, true])
    expect(calls.size).to eq(1)
    expect(User.find(first.id).deleted).to be(false)
  end
end
