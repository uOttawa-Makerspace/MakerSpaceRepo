# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see user_space_changes_concurrency_spec). Two admins saving
# the spaces of the same two staff members, listed in opposite orders, must not deadlock: each locks all the rows it
# was given before it changes a space, whatever order the form lists them in. Which row comes first is in user_spec.
RSpec.describe User, "spaces of several staff assigned under concurrency",
               type: :model, mutant_expression: "User.assign_spaces_to!" do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(StaffSpace, Space, User) }
  let!(:first_admin) { create(:user, :admin) }
  let!(:second_admin) { create(:user, :admin) }
  let!(:lower_staff) { create(:user, :staff) }
  let!(:higher_staff) { create(:user, :staff) }
  let!(:first_space) { create(:space) }
  let!(:second_space) { create(:space) }

  after { delete_created_since_mark(StaffSpace, Space, User) }

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # The first admin's save parks once it holds the rows of every staff member given, until resumed.
  # Returns the queue it signals when parked and the queue that resumes it.
  def park_first_save
    paused = Queue.new
    resume = Queue.new
    allow_any_instance_of(described_class).to receive(:add_listed_spaces!).and_wrap_original do |original, *args|
      if Thread.current == @first_thread
        @first_thread = nil
        paused << true
        ThreadPause.park(resume)
      end
      original.call(*args)
    end
    [paused, resume]
  end

  # The first admin lists the lower id first, the second admin the higher id first. The second save runs while the
  # first is parked; the first resumes once the second waits on a lock (or has finished).
  # Returns both threads, finished.
  def race_two_saves
    paused, resume = park_first_save
    threads = [start_first_save]
    ThreadPause.await(paused, "the first save")
    threads << in_thread { save_spaces([higher_staff, lower_staff], second_space, by: second_admin) }
    wait_until_blocked_or_done(threads.last)
    threads
  ensure
    resume&.<< true
    threads&.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
  end

  def start_first_save
    in_thread do
      @first_thread = Thread.current
      save_spaces([lower_staff, higher_staff], first_space, by: first_admin)
    end
  end

  # As the admin roles form sends it: user ids as strings, in the order listed.
  def save_spaces(staff, space, by:)
    described_class.assign_spaces_to!(staff.to_h { |user| [user.id.to_s, [space.id.to_s]] }, by: by)
  end

  def wait_until_blocked_or_done(thread)
    deadline = Time.current + 5
    Thread.pass until blocked_backends.positive? || !thread.alive? || Time.current > deadline
  end

  it "saves both, one after the other, without a deadlock" do
    results = race_two_saves.map(&:value)

    expect(results.grep(StandardError)).to be_empty
    [lower_staff, higher_staff].each do |staff|
      expect(StaffSpace.where(user_id: staff.id).pluck(:space_id)).to eq([second_space.id])
      recorded_by = AdminChange.where(subject_id: staff.id).order(:id).pluck(:actor_id)
      expect(recorded_by).to eq([first_admin.id, second_admin.id])
    end
  end

  it "skips a staff member whose demotion was being stored at the same moment" do
    demotion = -> { described_class.where(id: lower_staff.id).update_all(role: "regular_user") }

    while_another_writes(demotion) { save_spaces([lower_staff, higher_staff], first_space, by: first_admin) }

    expect(StaffSpace.where(space_id: first_space.id).pluck(:user_id)).to eq([higher_staff.id])
  end

  it "does not wait for a row that only refers to a staff member" do
    while_another_refers_to(lower_staff) { save_spaces([lower_staff], first_space, by: first_admin) }

    expect(StaffSpace.where(user_id: lower_staff.id).pluck(:space_id)).to eq([first_space.id])
  end
end
