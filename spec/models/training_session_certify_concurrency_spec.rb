# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see user_last_admin_concurrency_spec).
RSpec.describe TrainingSession, "#certify_trainees! under concurrency", type: :model do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(Certification, TrainingSession, Training, Skill, Space, User) }
  let!(:trainer) { create(:user, :admin) }
  let!(:space) { create(:space) }
  let!(:training) { create(:training) }
  let!(:trainees) { create_list(:user, 2) }
  let!(:session) do
    create(:training_session, user: trainer, space: space, training: training, level: "Beginner", users: trainees)
  end

  after do
    delete_join_rows_since_mark(:training_sessions_users, :training_session_id, TrainingSession)
    delete_created_since_mark(Certification, TrainingSession, Training, Skill, Space, User)
  end

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # Thread 1 pauses after its first duplicate check, before creating anything. Thread 2 then
  # certifies the same session: with the row lock it blocks (until thread 1 commits); without
  # it, it runs to completion right away and thread 1 later creates a second set.
  it "two concurrent certifications of one session leave exactly one active certification per trainee" do
    first = nil
    paused = Queue.new
    resume = Queue.new
    # pause right after the first "already certified?" answer (still "no"), before any create
    allow(Certification).to receive(:held_by).and_wrap_original do |original, *args|
      original.call(*args).tap do |relation|
        relation.define_singleton_method(:exists?) do |*a|
          super(*a).tap do
            if Thread.current == first
              first = nil
              paused << true
              ThreadPause.park(resume)
            end
          end
        end
      end
    end

    one = two = nil
    begin
      one = in_thread do
        first = Thread.current
        TrainingSession.find(session.id).certify_trainees!
      end
      ThreadPause.await(paused, "the first certification")
      two = in_thread { TrainingSession.find(session.id).certify_trainees! }
      deadline = Time.current + 5
      Thread.pass until blocked_backends.positive? || !two.alive? || Time.current > deadline
    ensure
      # however the main thread got here, never leave thread one parked on its row lock
      resume << true
      [one, two].compact.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
    end

    results = [one.value, two.value]
    expect(results.grep(StandardError)).to be_empty
    expect(Certification.where(user_id: trainees.map(&:id)).group(:user_id).count.values).to eq([1, 1])
    expect(results.map(&:duplicates).sort).to eq([0, 2])
  end
end
