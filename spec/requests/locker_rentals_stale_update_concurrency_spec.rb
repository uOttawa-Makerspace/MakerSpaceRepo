# frozen_string_literal: true

require "rails_helper"

# A staff page rendered while the rental was await_payment, then the Shopify payment activates the rental
# on ANOTHER connection (uncommitted, holding the row lock) while staff submit. The update takes the row lock
# first (lock! reloads), so it waits for the webhook's commit and then sees the paid, active rental:
#   - the stale cancel is REFUSED (never "cancelled" with an applied payment nobody looked at)
#   - a stale "assign" sends no second assigned mail and settles nothing
RSpec.describe "LockerRentals update racing a payment webhook", type: :request,
  mutant_expression: ["LockerRentalsController*", "LockerPaymentsController*"] do
  self.use_transactional_tests = false
  include ActiveJob::TestHelper

  let(:password) { "asa32A353#" }
  # Declared above the let!s, so it runs first: see delete_locker_records_since_mark.
  before { mark_ids(LockerRental, Locker, LockerSize, User) }
  let!(:staff) { create(:user, :staff) }
  let!(:rental) { create(:locker_rental, :await_payment) }

  after { delete_locker_records_since_mark }

  def log_in!
    post "/login_authentication", params: { username_email: staff.username, password: password }
    expect(response).to have_http_status(:redirect)
  end

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # Lets the parked lock holder go once a backend waits on a lock, or once the request is over without having
  # waited (the example then fails on what it sees instead of waiting out the bound).
  def release_once_blocked(resume, request_done, within:)
    race_thread do
      deadline = Time.current + within
      Thread.pass until blocked_backends.positive? || request_done.true? || Time.current > deadline
      resume << true
    end
  end

  # The webhook's transaction applies the payment and pauses before its commit; the request is made while it
  # holds the lock, and a releaser thread lets it commit once the request is seen waiting on the lock.
  def request_during_uncommitted_payment
    paused = Queue.new
    resume = Queue.new
    webhook = in_thread do
      LockerRental.transaction do
        LockerRental.find(rental.id).record_payment(shopify_order_id: "stale-1")
        paused << true
        ThreadPause.park(resume)
      end
    end
    ThreadPause.await(paused)
    request_done = Concurrent::AtomicBoolean.new(false)
    releaser = release_once_blocked(resume, request_done, within: 10)
    begin
      yield
    ensure
      request_done.make_true
    end
    releaser.join
    expect(webhook.value).not_to be_a(StandardError)
  end

  it "refuses a stale cancel: the rental stays active with its applied payment" do
    log_in!
    request_during_uncommitted_payment do
      patch locker_rental_path(rental), params: { expected_state: "await_payment", locker_rental: { state: "cancelled" } }
    end

    expect(response).to redirect_to(locker_rental_path(rental))
    expect(flash[:alert]).to include("changed while you had the page open")
    rental.reload
    expect(rental).to be_active
    expect(rental.locker_payments.sole).to be_applied
    expect(LockerRental.cancelled.where(id: rental.id)).to be_empty
  end

  it "a stale assign after the webhook activation sends no second assigned mail and settles nothing" do
    held = create(:locker_payment, :held, locker_rental: LockerRental.find(rental.id), shopify_order_id: "old-held")
    log_in!
    request_during_uncommitted_payment do
      patch locker_rental_path(rental), params: { expected_state: "await_payment", locker_rental: { state: "active", locker_id: rental.locker_id } }
    end

    expect(flash[:alert]).to include("changed while you had the page open")
    expect(held.reload).to be_held
    assigned = enqueued_jobs.select { |j| j["arguments"]&.first(2) == %w[LockerMailer locker_assigned] }
    expect(assigned.size).to eq(1) # the webhook's own mail only
  end

  it "an assign without the expected_state (e.g. JSON) on the already active rental changes no state: no mail, no settlement" do
    held = create(:locker_payment, :held, locker_rental: LockerRental.find(rental.id), shopify_order_id: "old-held-2")
    log_in!
    request_during_uncommitted_payment do
      patch locker_rental_path(rental), params: { locker_rental: { state: "active", locker_id: rental.locker_id } }
    end

    expect(held.reload).to be_held
    assigned = enqueued_jobs.select { |j| j["arguments"]&.first(2) == %w[LockerMailer locker_assigned] }
    expect(assigned.size).to eq(1)
    expect(rental.reload).to be_active
  end

  it "refuses to renew a rental cancelled on another connection while the renewal waited for its lock" do
    rental.update!(state: "active", owned_until: 2.days.ago)
    log_in!
    paused = Queue.new
    resume = Queue.new
    canceller = in_thread do
      LockerRental.transaction do
        LockerRental.find(rental.id).lock!.update!(state: :cancelled, cancelled_at: Time.current)
        paused << true
        resume.pop(timeout: ThreadPause::PARKED_TIMEOUT)
      end
    end
    ThreadPause.await(paused)
    releaser = race_thread do
      deadline = Time.current + 10
      Thread.pass until blocked_backends.positive? || Time.current > deadline
      resume << true
    end
    patch renew_locker_rental_path(rental)
    releaser.join
    expect(canceller.value).not_to be_a(StandardError)

    expect(response).to redirect_to(locker_rental_path(rental))
    expect(flash[:alert]).to eq("This locker rental is not renewable.")
    expect(rental.reload).to be_cancelled
  end

  it "calls Shopify to remove the draft only after the cancellation committed: no transaction (no row lock) is open" do
    rental.update_columns(shopify_draft_order_id: "gid://shopify/DraftOrder/9")
    open_during_call = []
    allow(Payments::ShopifyAdapter::DraftOrders).to receive(:delete) do |*|
      open_during_call << ActiveRecord::Base.connection.transaction_open?
      # and the cancellation is already visible to another connection
      open_during_call << race_thread { LockerRental.find(rental.id).cancelled? }.value
      true
    end
    log_in!
    patch locker_rental_path(rental), params: { expected_state: "await_payment", locker_rental: { state: "cancelled" } }

    expect(open_during_call).to eq([false, true])
    expect(rental.reload).to be_cancelled
    expect(rental.shopify_draft_order_id).to be_nil
  end

  it "resolving a payment waits for a settlement holding the rental lock (one lock serialises resolve and settle)" do
    held = create(:locker_payment, :held, locker_rental: LockerRental.find(rental.id), shopify_order_id: "ser-1")
    paused = Queue.new
    resume = Queue.new
    released_at = nil
    settler = race_thread do
      LockerRental.transaction do
        LockerRental.find(rental.id).lock!
        paused << true
        ThreadPause.park(resume)
        released_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
    ThreadPause.await(paused)
    log_in!
    request_done = Concurrent::AtomicBoolean.new(false)
    releaser = release_once_blocked(resume, request_done, within: 3)
    begin
      patch locker_rental_locker_payment_path(rental, held), params: { resolution: "dismissed" }
    ensure
      request_done.make_true
    end
    finished_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    releaser.join
    settler.join

    expect(held.reload.status).to eq("dismissed")
    expect(finished_at).to be >= released_at # the request did not run until the lock holder committed
  end
end
