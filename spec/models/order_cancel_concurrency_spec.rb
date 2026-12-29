# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see training_session_certify_concurrency_spec).
RSpec.describe Order, "#cancel! beside a checkout", type: :model do
  self.use_transactional_tests = false

  before { mark_ids(CcMoney, OrderItem, Order, ProficientProject, Training, Skill, User) }
  let!(:completed_status_existed) { OrderStatus.exists?(name: "Completed") }
  let!(:admin) { create(:user, :admin) }
  let!(:buyer) { create(:user) }
  let!(:paid) do
    create(:order, :completed, user: buyer).tap do |order|
      CcMoney.create!(user: buyer, cc: 10)
      CcMoney.create!(user: buyer, cc: -10, order: order)
    end
  end
  let!(:cart) do
    create(:order, user: buyer).tap do |order|
      create(:order_item, order: order, proficient_project: create(:proficient_project, cc: 10))
    end
  end

  # The rows are found by id above the marks, not through the let!s (spec/support/created_rows_mark.rb).
  after do
    delete_created_since_mark(CcMoney, OrderItem, Order)
    OrderStatus.where(name: "Completed").delete_all unless completed_status_existed
    delete_created_since_mark(ProficientProject, Training, Skill, User)
  end

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # The cancel pauses with its refund written and not yet committed. The buyer's checkout needs that money: with
  # the wallet lock it waits for the cancel and then spends the refund; without it, it reads the balance from
  # before the refund and is refused.
  it "makes a checkout wait for the refund, which it can then spend",
     mutant_expression: ["Order#cancel!", "Order.checkout!"] do
    paused = Queue.new
    resume = Queue.new
    cancelling = Order.find(paid.id)
    allow(cancelling).to receive(:update!).and_wrap_original do |original, *args|
      original.call(*args).tap do
        paused << true
        ThreadPause.park(resume)
      end
    end

    cancel = checkout = nil
    begin
      cancel = in_thread { cancelling.cancel!(by: admin) }
      ThreadPause.await(paused, "the cancel")
      checkout = in_thread { Order.checkout!(Order.find(cart.id), User.find(buyer.id)).first }
      deadline = Time.current + 5
      Thread.pass until blocked_backends.positive? || !checkout.alive? || Time.current > deadline
    ensure
      resume << true
      [cancel, checkout].compact.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
    end

    expect([cancel.value, checkout.value]).to eq(%i[cancelled completed])
    expect(Order.find(cart.id)).to be_completed
    expect(buyer.get_total_cc).to eq(0)
  end
end
