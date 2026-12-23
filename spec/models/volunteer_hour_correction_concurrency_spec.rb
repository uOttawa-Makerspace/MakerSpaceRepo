# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving. Two admins send a correction from forms drawn with the
# same value: the first pauses inside its transaction before writing the history row. The second must wait for
# the row lock and then see the first one's value; without the lock both would be accepted.
RSpec.describe VolunteerHour, "#correct under concurrency", type: :model, mutant_expression: "VolunteerHour*" do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(AdminChange, VolunteerHour, VolunteerTask, Space, Program, User) }
  let!(:admins) { create_list(:user, 2, :admin) }
  let!(:member) { create(:user, :volunteer_with_volunteer_program) }
  let!(:task) { create(:volunteer_task, hours: 3) }
  let!(:hour) { create(:volunteer_hour, user: member, volunteer_task: task, total_time: 3, approval: true) }

  after { delete_created_since_mark(AdminChange, VolunteerHour, VolunteerTask, Space, Program, User) }

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  def correct(value, admin)
    described_class.find(hour.id).correct(value, seen: "3.0", by: admin)
  end

  it "accepts one of two corrections made from the same value, and records only that one" do
    leader = nil
    paused = Queue.new
    resume = Queue.new
    allow_any_instance_of(User).to receive(:record_change!).and_wrap_original do |original, *args, **details|
      if Thread.current == leader
        leader = nil
        paused << true
        ThreadPause.park(resume)
      end
      original.call(*args, **details)
    end

    one = in_thread do
      leader = Thread.current
      correct("2", admins.first)
    end
    ThreadPause.await(paused)
    two = in_thread { correct("5", admins.last) }
    deadline = Time.current + 5
    Thread.pass until blocked_backends.positive? || !two.alive? || Time.current > deadline
    resume << true

    expect([one.value, two.value]).to eq([true, false])
    expect(hour.reload.total_time).to eq(2)
    expect(AdminChange.where(subject_id: member.id).map { |change| change.details["to"] }).to eq(["2.0"])
  end
end
