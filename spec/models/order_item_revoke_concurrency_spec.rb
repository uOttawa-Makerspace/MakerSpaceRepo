# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see training_session_certify_concurrency_spec).
RSpec.describe OrderItem, "#revoke under concurrency", type: :model do
  self.use_transactional_tests = false

  before { mark_ids(ProficientProjectSession, Certification, OrderItem, Order, ProficientProject, Training, Skill, User) }
  let!(:completed_status_existed) { OrderStatus.exists?(name: "Completed") }
  let!(:staff) { create(:user, :admin) }
  let!(:buyer) { create(:user) }
  let!(:project) { create(:proficient_project) }
  let!(:items) do
    Array.new(2) do
      create(:order_item, order: create(:order, :completed, user_id: buyer.id), proficient_project: project,
                          status: "Waiting for approval")
    end
  end

  before { items.each { |i| i.award!(staff) } }

  # The rows are found by id above the marks, not through the let!s (spec/support/created_rows_mark.rb).
  after do
    delete_created_since_mark(ProficientProjectSession, Certification, OrderItem, Order)
    OrderStatus.where(name: "Completed").delete_all unless completed_status_existed
    delete_created_since_mark(ProficientProject, Training, Skill, User)
  end

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # Thread 1 pauses after learning that the sibling is still awarded. Thread 2 then revokes the
  # sibling: with the per-user-and-project lock it waits for thread 1; without it, it also sees the
  # first item as awarded, and both skip the deactivation, leaving the badge active.
  it "two admins revoking sibling items at once still deactivate the badge",
     mutant_expression: ["OrderItem#revoke", "OrderItem#lock_project_items"] do
    first = nil
    paused = Queue.new
    resume = Queue.new
    allow(OrderItem).to receive(:awarded).and_wrap_original do |original, *args|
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
        OrderItem.find(items[0].id).revoke(staff)
      end
      ThreadPause.await(paused, "the first revoke")
      two = in_thread { OrderItem.find(items[1].id).revoke(staff) }
      deadline = Time.current + 5
      Thread.pass until blocked_backends.positive? || !two.alive? || Time.current > deadline
    ensure
      resume << true
      [one, two].compact.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
    end

    expect([one.value, two.value]).to eq([true, true])
    expect(OrderItem.where(id: items.map(&:id)).pluck(:status)).to all(eq("Revoked"))
    expect(Certification.where(user_id: buyer.id)).to be_empty
  end

  # The revoke reads the certification again under its lock, so a demotion under way keeps its reason, which a
  # restore looks for.
  it "keeps the reason of a demotion made at the same moment as the last revoke",
     mutant_expression: ["OrderItem#revoke", "OrderItem#deactivate_badge"] do
    certification = Certification.find_by!(user_id: buyer.id)
    admin = create(:user, :admin)
    items[1].revoke(staff)
    demotion = lambda do
      Certification.find(certification.id).update_standing!({ active: false, demotion_reason: "Unsafe" }, by: admin)
    end

    while_another_writes(demotion) { OrderItem.find(items[0].id).revoke(staff) }

    stored = Certification.unscoped.find(certification.id)
    expect(stored).to have_attributes(active: false, demotion_reason: "Unsafe", demotion_staff_id: admin.id)
    stored.update_standing!({ active: true }, by: admin)
    expect(buyer.reload).to have_attributes(flagged: false, flag_message: "")
  end

  # The cancel holds the order row when the approval starts: the approval waits for it and then finds the order
  # cancelled.
  it "refuses an approval that arrives while the order is being cancelled",
     mutant_expression: ["OrderItem#lock_order_and_items", "OrderItem#award!"] do
    items[0].revoke(staff)
    paused = Queue.new
    resume = Queue.new
    cancel = approval = nil
    begin
      cancel = in_thread do
        Order.transaction do
          Order.where(id: items[0].order_id).update_all(cancelled_at: Time.current)
          paused << true
          ThreadPause.park(resume)
        end
      end
      ThreadPause.await(paused, "the cancel")
      approval = in_thread { OrderItem.find(items[0].id).award!(staff) }
      deadline = Time.current + 5
      Thread.pass until blocked_backends.positive? || !approval.alive? || Time.current > deadline
    ensure
      resume << true
      [cancel, approval].compact.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
    end

    expect(approval.value).to be(false)
    expect(OrderItem.where(id: items[0].id).pick(:status)).to eq("Revoked")
  end
end
