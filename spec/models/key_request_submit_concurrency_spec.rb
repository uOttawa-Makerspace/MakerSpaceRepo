# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see order_item_revoke_concurrency_spec).
RSpec.describe KeyRequest, "#submit under concurrency", type: :model, mutant_expression: "KeyRequest#submit" do
  self.use_transactional_tests = false

  before { mark_ids(KeyRequest, Space, User) }
  let!(:kr) do
    create(:key_request, :all_questions_answered, user: create(:user, :staff), supervisor: create(:user, :admin),
                                                  space: create(:space))
  end

  after { delete_created_since_mark(KeyRequest, Space, User) }

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # The first submission pauses while it holds the lock, before it saves; the second waits for it.
  it "submits once when two submissions arrive together" do
    first = KeyRequest.find(kr.id)
    paused = Queue.new
    resume = Queue.new
    allow(first).to receive(:update).and_wrap_original do |original, *args|
      paused << true
      ThreadPause.park(resume)
      original.call(*args)
    end

    one = two = nil
    waited = false
    begin
      one = in_thread { first.submit }
      ThreadPause.await(paused, "the first submission")
      two = in_thread { KeyRequest.find(kr.id).submit }
      deadline = Time.current + 5
      Thread.pass until (waited = blocked_backends.positive?) || !two.alive? || Time.current > deadline
    ensure
      resume << true
      [one, two].compact.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
    end

    expect(waited).to be(true)
    expect([one.value, two.value]).to eq([true, false])
    expect(KeyRequest.find(kr.id).status).to eq("waiting_for_approval")
  end
end
