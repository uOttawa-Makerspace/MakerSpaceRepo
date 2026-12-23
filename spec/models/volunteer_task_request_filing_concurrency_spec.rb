# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see volunteer_task_request_award_concurrency_spec).
RSpec.describe VolunteerTaskRequest, ".file_for under concurrency", type: :model do
  self.use_transactional_tests = false

  before { mark_ids(VolunteerTaskRequest, VolunteerTask, Space, Program, User) }
  let!(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
  let!(:task) { create(:volunteer_task) }

  after { delete_created_since_mark(VolunteerTaskRequest, VolunteerTask, Space, Program, User) }

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # The first request pauses while it holds the member's lock, before it saves; the second waits for it.
  it "stores one request when the member asks twice at the same moment" do
    leader = nil
    paused = Queue.new
    resume = Queue.new
    allow_any_instance_of(VolunteerTaskRequest).to receive(:save).and_wrap_original do |original, *args|
      if Thread.current == leader
        leader = nil
        paused << true
        ThreadPause.park(resume)
      end
      original.call(*args)
    end

    one = two = nil
    waited = false
    begin
      one = in_thread do
        leader = Thread.current
        VolunteerTaskRequest.file_for(User.find(volunteer.id), task)
      end
      ThreadPause.await(paused, "the first request")
      two = in_thread { VolunteerTaskRequest.file_for(User.find(volunteer.id), task) }
      deadline = Time.current + 5
      Thread.pass until (waited = blocked_backends.positive?) || !two.alive? || Time.current > deadline
    ensure
      resume << true
      [one, two].compact.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
    end

    expect(waited).to be(true)
    expect(one.value).to be_a(VolunteerTaskRequest)
    expect(two.value).to be_nil
    expect(VolunteerTaskRequest.where(user_id: volunteer.id, volunteer_task_id: task.id).count).to eq(1)
  end
end
