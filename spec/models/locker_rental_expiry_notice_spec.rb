# frozen_string_literal: true

require "rails_helper"

# What LockerRental.notify_expired_rentals! queues and reports, and what LockerRental#send_expiry_notice! answers.
# The mail itself, the schedule and the retry rules are pinned in the rake task and job specs.
RSpec.describe LockerRental, type: :model,
                             mutant_expression: ["LockerRental.notify_expired_rentals!",
                                                 "LockerRental#send_expiry_notice!",
                                                 "LockerRental#expiry_notice_skip_reason"] do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  def expired_rental(**attributes)
    create(:locker_rental, :active, owned_until: 2.days.ago, **attributes)
  end

  def notify
    lines = []
    count = described_class.notify_expired_rentals!(log: ->(line) { lines << line })
    [count, lines]
  end

  before { ActionMailer::Base.deliveries.clear }

  describe ".notify_expired_rentals!" do
    it "queues a notice for every due rental, returns how many and logs each with its locker" do
      first = expired_rental
      second = expired_rental

      count, lines = notify

      expect(count).to eq(2)
      expect(lines).to eq([first, second].map do |rental|
        "Sent expiration notice for Locker Rental ##{rental.id} (Locker ##{rental.locker.specifier})"
      end)
      expect { perform_enqueued_jobs }.to change { ActionMailer::Base.deliveries.size }.by(2)
    end

    it "cannot meet a due rental that has no locker, because the database refuses an active rental without one" do
      rental = expired_rental

      expect do
        described_class.transaction(requires_new: true) do
          described_class.connection.execute("UPDATE locker_rentals SET locker_id = NULL WHERE id = #{rental.id}")
        end
      end.to raise_error(ActiveRecord::StatementInvalid, /locker_rentals_reserved_has_locker_check/)
      line = "Sent expiration notice for Locker Rental ##{rental.id} (Locker ##{rental.locker.specifier})"
      expect(notify).to eq([1, [line]])
    end

    it "returns zero and logs nothing when no rental is due" do
      create(:locker_rental, :active, owned_until: 1.day.from_now)

      expect(notify).to eq([0, []])
    end

    it "skips a rental whose renter was deactivated, says so, and carries on with the next one" do
      skipped = expired_rental
      skipped.rented_by.deactivate!
      sent = expired_rental

      count, lines = notify

      expect(count).to eq(1)
      expect(lines).to eq(
        ["Skipped Locker Rental ##{skipped.id}: renter is deactivated or deleted, not notified",
         "Sent expiration notice for Locker Rental ##{sent.id} (Locker ##{sent.locker.specifier})"]
      )
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[sent.rented_by.email]])
    end

    # A renter row that was removed, or has no address, cannot be mailed: a row that got there by a write that
    # skipped the validations (the model refuses both).
    it "skips a rental whose renter row is gone, says so, and carries on with the next one" do
      orphan = expired_rental
      described_class.connection.execute("UPDATE locker_rentals SET rented_by_id = NULL WHERE id = #{orphan.id}")
      sent = expired_rental

      count, lines = notify

      expect(count).to eq(1)
      expect(lines.size).to eq(2)
      expect(lines.first).to eq("Skipped Locker Rental ##{orphan.id}: renter has no email address, not notified")
      expect(lines.last).to include("##{sent.id}")
    end

    it "skips a rental whose renter has no address, says so, and carries on with the next one" do
      mute = expired_rental
      User.connection.execute("UPDATE users SET email = '' WHERE id = #{mute.rented_by_id}")
      sent = expired_rental

      count, lines = notify

      expect(count).to eq(1)
      expect(lines.size).to eq(2)
      expect(lines.first).to eq("Skipped Locker Rental ##{mute.id}: renter has no email address, not notified")
      expect(lines.last).to include("##{sent.id}")
      expect { perform_enqueued_jobs }.to change { ActionMailer::Base.deliveries.size }.by(1)
    end

    it "logs to the application log by default" do
      rental = expired_rental
      app_log = instance_spy(ActiveSupport::Logger)
      allow(Rails).to receive(:logger).and_return(app_log)

      described_class.notify_expired_rentals!

      sent = "Sent expiration notice for Locker Rental ##{rental.id} (Locker ##{rental.locker.specifier})"
      expect(app_log).to have_received(:info).with("[LockerRental] #{sent}")
    end
  end

  describe "#send_expiry_notice!" do
    it "records the claim at the given time, sends the notice and answers true" do
      rental = expired_rental
      now = whole_second_now

      expect(rental.send_expiry_notice!(now)).to be(true)

      expect(rental.reload).to have_attributes(notified_of_cancellation_at: now, contacted_for_clearance: true)
      expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[rental.rented_by.email]])
    end

    it "answers false and records nothing when the renter was deactivated" do
      rental = expired_rental
      rental.rented_by.deactivate!

      expect(rental.send_expiry_notice!).to be(false)

      expect(rental.reload).to have_attributes(notified_of_cancellation_at: nil, contacted_for_clearance: false)
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "answers false and sends nothing when the notice was already recorded" do
      rental = expired_rental
      expect(rental.send_expiry_notice!).to be(true)
      ActionMailer::Base.deliveries.clear

      expect(rental.send_expiry_notice!).to be(false)
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "uses the current time when none is given" do
      rental = expired_rental
      now = whole_second_now

      travel_to(now) { rental.send_expiry_notice! }

      expect(rental.reload.notified_of_cancellation_at).to eq(now)
    end
  end
end
