# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see order_item_revoke_concurrency_spec).
RSpec.describe OrderItem, "#submit_for_approval under concurrency", type: :model,
               mutant_expression: ["OrderItem#submit_for_approval", "OrderItem#lock_order_and_items",
                                   "OrderItem#lock_project_items"] do
  self.use_transactional_tests = false

  before { mark_ids(ActiveStorage::Attachment, ActiveStorage::Blob, OrderItem, Order, ProficientProject, Training, Skill, User) }
  let!(:completed_status_existed) { OrderStatus.exists?(name: "Completed") }
  let!(:item) do
    create(:order_item, order: create(:order, :completed, user_id: create(:user).id),
                        proficient_project: create(:proficient_project))
  end

  # The rows are found by id above the marks, not through the let!s (spec/support/created_rows_mark.rb).
  after do
    created_since_mark(ActiveStorage::Attachment).delete_all
    created_since_mark(ActiveStorage::Blob).find_each(&:purge)
    delete_created_since_mark(OrderItem, Order)
    OrderStatus.where(name: "Completed").delete_all unless completed_status_existed
    delete_created_since_mark(ProficientProject, Training, Skill, User)
  end

  def upload
    Rack::Test::UploadedFile.new(Rails.root.join("spec/support/assets/RepoFile1.pdf"), "application/pdf")
  end

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # The first submission pauses while it holds the lock, before it saves. The second waits for it, then
  # finds the item no longer in progress.
  it "submits once and stores the files once when two submissions arrive together" do
    first = OrderItem.find(item.id)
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
      one = in_thread { first.submit_for_approval(user_comments: "first", files: [upload]) }
      ThreadPause.await(paused, "the first submission")
      two = in_thread { OrderItem.find(item.id).submit_for_approval(user_comments: "second", files: [upload]) }
      deadline = Time.current + 5
      Thread.pass until (waited = blocked_backends.positive?) || !two.alive? || Time.current > deadline
    ensure
      resume << true
      [one, two].compact.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
    end

    expect(waited).to be(true)
    expect([one.value, two.value]).to eq([true, false])
    stored = OrderItem.find(item.id)
    expect(stored).to have_attributes(status: "Waiting for approval", user_comments: "first")
    expect(stored.files.count).to eq(1)
    expect(stored.files.first.download).to eq(upload.read.b)
  end
end
