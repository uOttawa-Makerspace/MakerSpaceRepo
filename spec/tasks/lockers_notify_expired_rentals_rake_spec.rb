# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "lockers:notify_expired_rentals",
  mutant_expression: ["LockerRental.notify_expired_rentals!", "LockerRental#send_expiry_notice!"] do
  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("lockers:notify_expired_rentals")
    Rake::Task["lockers:notify_expired_rentals"].reenable
    ActionMailer::Base.deliveries.clear
  end

  def expired_rental
    create(:locker_rental, :active, owned_until: 2.days.ago)
  end

  def run_task
    perform_enqueued_jobs { Rake::Task["lockers:notify_expired_rentals"].invoke }
  end

  it "notifies an eligible renter and records the bookkeeping columns" do
    rental = expired_rental
    expect { run_task }.to output(/Sent expiration notice for Locker Rental ##{rental.id}/).to_stdout
    expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[rental.rented_by.email]])
    expect(rental.reload).to have_attributes(contacted_for_clearance: true)
    expect(rental.notified_of_cancellation_at).to be_present
  end

  {
    "deactivated" => ->(u) { u.deactivate! },
    "soft-deleted" => ->(u) { u.update_columns(deleted: true) }
  }.each do |label, change|
    it "skips the whole row for a #{label} renter: no mail, and the 'notified' bookkeeping is NOT set, so staff still chase it" do
      rental = expired_rental
      change.call(rental.rented_by)
      expect { run_task }.to output(/Skipped Locker Rental ##{rental.id}/).to_stdout
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(rental.reload).to have_attributes(contacted_for_clearance: false, notified_of_cancellation_at: nil)
    end
  end

  describe "the notice window (LockerRental::EXPIRY_NOTICE_WINDOW)" do
    include ActiveSupport::Testing::TimeHelpers

    it "is 14 days, with one grace day" do
      expect(LockerRental::EXPIRY_NOTICE_WINDOW).to eq(14.days)
      expect(LockerRental::EXPIRY_NOTICE_GRACE).to eq(1.day)
    end

    it "notifies rentals that expired inside window plus grace, not one just outside, and none that is still running" do
      now = Time.current.change(usec: 0)
      travel_to(now) do
        inside = create(:locker_rental, :active, owned_until: now - 14.days + 1.minute)
        edge = create(:locker_rental, :active, owned_until: now - 15.days)
        outside = create(:locker_rental, :active, owned_until: now - 15.days - 1.minute)
        running = create(:locker_rental, :active, owned_until: now + 1.day)
        indefinite = create(:locker_rental, :active, owned_until: 1.day.from_now).tap { |r| r.update_columns(owned_until: nil) }

        expect(LockerRental.expiry_notice_due).to contain_exactly(inside, edge)
        run_task
        expect(ActionMailer::Base.deliveries.size).to eq(2)
        expect([outside, running, indefinite].map { |r| r.reload.notified_of_cancellation_at }).to all(be_nil)
      end
    end

    it "sends one mail per rental when two runs overlap (the second sees the rental the first already claimed)" do
      rental = expired_rental
      stale = LockerRental.expiry_notice_due.to_a
      run_task
      Rake::Task["lockers:notify_expired_rentals"].reenable
      relation = Object.new
      relation.define_singleton_method(:find_each) { |&blk| stale.each(&blk) }
      real = LockerRental.method(:expiry_notice_due)
      allow(LockerRental).to receive(:expiry_notice_due) { |*args| args.empty? ? relation : real.call(*args) }
      expect { run_task }.not_to(change { ActionMailer::Base.deliveries.size })
      expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[rental.rented_by.email]])
    end

    it "logs the rental id, never the renter's address" do
      rental = expired_rental
      lines = []
      LockerRental.notify_expired_rentals!(log: ->(l) { lines << l })
      expect(lines.join).to include("##{rental.id}")
      expect(lines.join).not_to include(rental.rented_by.email)
    end

    # A process that dies cannot be simulated in-process, so the death is a lost enqueue: the queue adapter raises an
    # error that is not a StandardError (NoMemoryError, so no rescue in the task can handle it), exactly as if the
    # process stopped at the enqueue. The next run has to find the rental still due and mail it once.
    it "leaves the rental due, and mails it once on the next run, when the process dies while queueing the mail" do
      rental = expired_rental
      process_death = NoMemoryError
      allow(ActiveJob::Base.queue_adapter).to receive(:enqueue).and_raise(process_death)
      expect { LockerRental.notify_expired_rentals! }.to raise_error(process_death)
      expect(rental.reload).to have_attributes(notified_of_cancellation_at: nil, contacted_for_clearance: false)

      allow(ActiveJob::Base.queue_adapter).to receive(:enqueue).and_call_original
      Rake::Task["lockers:notify_expired_rentals"].reenable
      run_task
      expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[rental.rented_by.email]])
      expect(rental.reload).to have_attributes(contacted_for_clearance: true)
      expect(rental.notified_of_cancellation_at).to be_present
    end

    it "records nothing when the mail cannot be sent, so the next run mails it" do
      rental = expired_rental
      mail = instance_double(ActionMailer::MessageDelivery)
      allow(mail).to receive(:deliver_now).and_raise(RuntimeError, "smtp down")
      parameterized = double("parameterized mailer", rental_expired: mail)
      allow(LockerMailer).to receive(:with).and_return(parameterized)
      expect { rental.send_expiry_notice! }.to raise_error("smtp down")
      expect(rental.reload).to have_attributes(notified_of_cancellation_at: nil, contacted_for_clearance: false)
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "sends one mail when the rental is queued twice before either job runs" do
      rental = expired_rental
      2.times { LockerRental.notify_expired_rentals! }
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[rental.rented_by.email]])
    end

    it "skips a renter deactivated after the notice was queued: no mail, and the rental stays unrecorded" do
      rental = expired_rental
      LockerRental.notify_expired_rentals!
      rental.rented_by.deactivate!
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(rental.reload).to have_attributes(notified_of_cancellation_at: nil, contacted_for_clearance: false)
    end

    it "sets the contacted flag together with the claim, when the mail is sent" do
      rental = expired_rental
      perform_enqueued_jobs { LockerRental.notify_expired_rentals! }
      expect(rental.reload).to have_attributes(contacted_for_clearance: true)
      expect(rental.notified_of_cancellation_at).to be_present
    end

    it "does not claim or mail a rental renewed (or cancelled) between loading and claiming" do
      renewed = expired_rental
      cancelled = expired_rental
      stale = LockerRental.expiry_notice_due.to_a
      renewed.update!(owned_until: 3.months.from_now)
      cancelled.update_columns(state: "cancelled")
      relation = Object.new
      relation.define_singleton_method(:find_each) { |&blk| stale.each(&blk) }
      real = LockerRental.method(:expiry_notice_due)
      allow(LockerRental).to receive(:expiry_notice_due) { |*args| args.empty? ? relation : real.call(*args) }

      perform_enqueued_jobs { LockerRental.notify_expired_rentals! }
      expect(ActionMailer::Base.deliveries).to be_empty
      expect([renewed, cancelled].map { |r| r.reload.notified_of_cancellation_at }).to all(be_nil)
    end

    it "mails a rental once: a second run finds nothing" do
      expired_rental
      run_task
      Rake::Task["lockers:notify_expired_rentals"].reenable
      expect { run_task }.not_to(change { ActionMailer::Base.deliveries.size })
    end

    it "does not touch a cancelled rental" do
      rental = create(:locker_rental, :active, owned_until: 2.days.ago)
      rental.update_columns(state: "cancelled")
      run_task
      expect(ActionMailer::Base.deliveries).to be_empty
    end
  end
end
