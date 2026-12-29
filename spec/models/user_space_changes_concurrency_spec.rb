# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see user_booking_access_concurrency_spec). Two admins
# changing one staff member's spaces at once must each record only the spaces they changed.
RSpec.describe User, "space changes recorded under concurrency", type: :model,
                                                              mutant_expression: "User#recording_space_changes" do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(StaffSpace, Space, User) }
  let!(:first_admin) { create(:user, :admin) }
  let!(:second_admin) { create(:user, :admin) }
  let!(:staff) { create(:user, :staff) }
  let!(:first_space) { create(:space) }
  let!(:second_space) { create(:space) }

  # Another staff member of both spaces: the history of one member counts only their own rows.
  before do
    colleague = create(:user, :staff)
    [first_space, second_space].each { |space| StaffSpace.create!(user: colleague, space: space) }
  end

  after { delete_created_since_mark(StaffSpace, Space, User) }

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # The first admin's change parks after it read the spaces held before, still in its transaction, until resumed.
  # Returns the queue it signals when parked and the queue that resumes it.
  def park_first_space_change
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

  # The second admin's change runs while the first is parked: with the user row lock it waits for the first to
  # commit; without it, it commits in between, and the first counts the second admin's space as its own.
  # Returns both threads, finished.
  def race_two_space_changes
    paused, resume = park_first_space_change
    threads = [start_first_change]
    ThreadPause.await(paused, "the first space change")
    threads << in_thread { add_space(second_space, by: second_admin) }
    wait_until_blocked_or_done(threads.last)
    threads
  ensure
    resume&.<< true
    threads&.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
  end

  def start_first_change
    in_thread do
      @first_thread = Thread.current
      add_space(first_space, by: first_admin)
    end
  end

  def add_space(space, by:) = described_class.find(staff.id).add_spaces!([space.id], by: by)

  def wait_until_blocked_or_done(thread)
    deadline = Time.current + 5
    Thread.pass until blocked_backends.positive? || !thread.alive? || Time.current > deadline
  end

  it "records each admin's own added space" do
    results = race_two_space_changes.map(&:value)

    expect(results.grep(StandardError)).to be_empty
    expect(StaffSpace.where(user_id: staff.id).pluck(:space_id)).to contain_exactly(first_space.id, second_space.id)
    recorded = AdminChange.where(subject_id: staff.id).order(:id)
                          .map { |c| [c.actor_id, *c.details.values_at("added", "removed").map { _1.pluck("id") }] }
    expect(recorded).to contain_exactly([first_admin.id, [first_space.id], []],
                                        [second_admin.id, [second_space.id], []])
  end
end
