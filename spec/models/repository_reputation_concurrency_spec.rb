# frozen_string_literal: true

require "rails_helper"

# Real second connections, committed data. The members' reputation is moved one row at a time, in the order every
# write of several members' rows uses (User.in_lock_order), so two of them cannot each wait for the other.
RSpec.describe Repository, "members' reputation moved under concurrency", type: :model,
  mutant_expression: "Repository::Reputable#move_members_reputation" do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(ActiveStorage::Attachment, ActiveStorage::Blob, Like, Photo, described_class, User) }
  let!(:regular) { create(:user, :regular_user) }
  # Admins come first in lock order, so this one is locked first although it was created, and is stored, second.
  let!(:admin) { create(:user, :admin) }
  let!(:fan) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: regular, users: [regular, admin]) }

  after do
    delete_join_rows_since_mark(:repositories_users, :repository_id, described_class)
    created_since_mark(Like).delete_all
    delete_blobs_since_mark
    delete_created_since_mark(Photo, described_class, User)
  end

  # Another write of the same two members: it holds the first in lock order, then moves the second once the like is
  # waiting.
  def other_write(held, resume)
    in_thread do
      User.transaction do
        User.find(admin.id).increment!(:reputation, 1)
        held << database_session
        ThreadPause.park(resume)
        User.find(regular.id).increment!(:reputation, 1)
      end
    end
  end

  it "gives every member the reputation while another write holds one of them" do
    held = Queue.new
    resume = Queue.new
    other = other_write(held, resume)
    session = ThreadPause.await(held, "the other write")
    liking = in_thread { Like.give(described_class.find(repo.id), fan) }
    met = release_once_waited_for(session, resume, Queue.new)

    expect([liking.value, other.value].grep(StandardError)).to eq([])
    expect(met).to be(true)
    expect(User.where(id: [regular.id, admin.id]).pluck(:reputation)).to eq([6, 6])
  end
end
