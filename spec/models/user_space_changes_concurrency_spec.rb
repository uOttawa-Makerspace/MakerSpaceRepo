# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see user_booking_access_concurrency_spec). Two admins
# changing one staff member's spaces at once must each record only the spaces they changed.
RSpec.describe User, "space changes recorded under concurrency", type: :model do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(StaffSpace, Space, User) }
  let!(:first_admin) { create(:user, :admin) }
  let!(:second_admin) { create(:user, :admin) }
  let!(:staff) { create(:user, :staff) }
  let!(:first_space) { create(:space) }
  let!(:second_space) { create(:space) }

  after { delete_created_since_mark(StaffSpace, Space, User) }

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # The first admin's change parks after it read the spaces held before, still in its transaction. The second
  # admin's change then runs: with the user row lock it waits for the first to commit; without it, it commits in
  # between, and the first counts the second admin's space as its own.
  def race_two_space_changes
    first = nil
    paused = Queue.new
    resume = Queue.new
    allow_any_instance_of(described_class).to receive(:add_listed_spaces!).and_wrap_original do |original, *args|
      if Thread.current == first
        first = nil
        paused << true
        ThreadPause.park(resume)
      end
      original.call(*args)
    end

    one = two = nil
    begin
      one = in_thread do
        first = Thread.current
        described_class.find(staff.id).add_spaces!([first_space.id], by: first_admin)
      end
      ThreadPause.await(paused, "the first space change")
      two = in_thread { described_class.find(staff.id).add_spaces!([second_space.id], by: second_admin) }
      deadline = Time.current + 5
      Thread.pass until blocked_backends.positive? || !two.alive? || Time.current > deadline
    ensure
      resume << true
      [one, two].compact.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
    end
    [one.value, two.value]
  end

  it "records each admin's own added space" do
    results = race_two_space_changes

    expect(results.grep(StandardError)).to be_empty
    expect(StaffSpace.where(user_id: staff.id).pluck(:space_id)).to contain_exactly(first_space.id, second_space.id)
    recorded = AdminChange.where(subject_id: staff.id).order(:id)
                          .map { |change| [change.actor_id, change.details["added"].pluck("id")] }
    expect(recorded).to contain_exactly([first_admin.id, [first_space.id]], [second_admin.id, [second_space.id]])
  end
end
