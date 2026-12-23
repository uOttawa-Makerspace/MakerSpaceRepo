# frozen_string_literal: true

require "rails_helper"

# Characterization of LockerRental (chunk 7). Pins validations, scopes, the
# predicate helpers, record_payment, and the exact value of
# Semester#end_of_term (the last moment of the term's last day in the
# app time zone).
RSpec.describe LockerRental, type: :model do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  before { ActionMailer::Base.deliveries.clear }

  describe "expiry notice reset on renewal",
    mutant_expression: ["LockerRental#owned_until_moved_later?", "LockerRental#assign_owned_until",
                        "LockerRental"] do
    let(:told_at) { 2.days.ago.change(usec: 0) }
    let(:rental) do
      create(:locker_rental, :active, owned_until: 3.days.ago).tap do |r|
        r.update_columns(notified_of_cancellation_at: told_at, contacted_for_clearance: true)
      end
    end

    it "clears the notice record when owned_until moves later, so the next expiry is announced" do
      rental.extend_until(4.months.from_now)
      expect(rental.reload).to have_attributes(notified_of_cancellation_at: nil, contacted_for_clearance: false)
    end

    it "clears a notice recorded after the record was first loaded, once the row is locked for the edit" do
      rental.update_columns(notified_of_cancellation_at: nil, contacted_for_clearance: false)
      stale = LockerRental.find(rental.id)
      LockerRental.where(id: rental.id).update_all(notified_of_cancellation_at: told_at, contacted_for_clearance: true)

      stale.lock!
      stale.assign_owned_until(4.months.from_now)
      stale.save!

      expect(rental.reload).to have_attributes(notified_of_cancellation_at: nil, contacted_for_clearance: false)
    end

    it "clears it when the rental becomes indefinite" do
      rental.indefinite = "1"
      rental.extend_until(nil)
      expect(rental.reload.notified_of_cancellation_at).to be_nil
    end

    it "clears a notice recorded after the instance was loaded, when extended from a stale instance" do
      stale = LockerRental.find(create(:locker_rental, :active, owned_until: 3.days.ago).id)
      LockerRental.where(id: stale.id).update_all(notified_of_cancellation_at: told_at, contacted_for_clearance: true)
      expect(stale.extend_until(4.months.from_now)).to be(true)
      expect(stale.reload).to have_attributes(notified_of_cancellation_at: nil, contacted_for_clearance: false)
    end

    it "keeps the notice when extend_until moves the date earlier" do
      expect(rental.extend_until(5.days.ago)).to be(true)
      expect(rental.reload).to have_attributes(notified_of_cancellation_at: told_at, contacted_for_clearance: true)
    end

    it "clears the notice when extend_until makes the rental indefinite, and saves the other attributes" do
      rental.indefinite = "1"
      expect(rental.extend_until(nil, staff_notes: "kept")).to be(true)
      expect(rental.reload).to have_attributes(owned_until: nil, notified_of_cancellation_at: nil, staff_notes: "kept")
    end

    it "returns false and saves nothing when the rental is invalid" do
      expect(rental.extend_until(nil)).to be(false)
      expect(rental.reload).to have_attributes(notified_of_cancellation_at: told_at)
    end

    it "does not touch a notice recorded on a rental being created" do
      told = create(:locker_rental, :active, owned_until: 3.days.ago, notified_of_cancellation_at: told_at, contacted_for_clearance: true)
      expect(told.reload).to have_attributes(notified_of_cancellation_at: told_at, contacted_for_clearance: true)
    end

    it "keeps it when owned_until moves earlier or is not changed" do
      rental.extend_until(5.days.ago)
      rental.update!(staff_notes: "chasing")
      expect(rental.reload).to have_attributes(notified_of_cancellation_at: told_at, contacted_for_clearance: true)
    end

    it "leaves a staff-set contacted flag alone when no notice was recorded" do
      plain = create(:locker_rental, :active, owned_until: 3.days.ago)
      plain.update_columns(contacted_for_clearance: true)
      plain.extend_until(2.months.from_now)
      expect(plain.reload.contacted_for_clearance).to be(true)
    end
  end

  describe "#renewable?" do
    it "is true for expired active rentals" do
      rental = build(:locker_rental, :active, owned_until: 1.week.ago)
      expect(rental.renewable?).to be true
    end

    it "is false for active rentals that are not expired" do
      rental = build(:locker_rental, :active, owned_until: 1.week.from_now)
      expect(rental.renewable?).to be false
    end

    it "is false for await_payment rentals" do
      rental = build(:locker_rental, :await_payment, owned_until: 1.week.ago)
      expect(rental.renewable?).to be false
    end
  end

  describe "validations" do
    it "defaults to reviewing and needs no decided_by/locker while reviewing" do
      rental = LockerRental.new(rented_by: create(:user))
      expect(rental.state).to eq("reviewing")
      expect(rental).to be_valid
    end

    it "rejects an unknown state (enum validate: true)" do
      rental = build(:locker_rental, state: "bogus")
      expect(rental).not_to be_valid
      expect(rental.errors[:state]).to be_present
    end

    it "requires an owner" do
      rental = build(:locker_rental, rented_by: nil)
      expect(rental).not_to be_valid
      expect(rental.errors[:rented_by]).to be_present
    end

    it "requires a locker and a decider once await_payment or active" do
      %i[await_payment active].each do |state|
        rental = build(:locker_rental, state: state, locker: nil, decided_by: nil, owned_until: 1.day.from_now)
        expect(rental).not_to be_valid
        expect(rental.errors[:locker]).to be_present
        expect(rental.errors[:decided_by]).to be_present
      end
    end

    it "requires owned_until for active rentals unless indefinite == '1'" do
      rental = build(:locker_rental, :active, owned_until: nil)
      expect(rental).not_to be_valid
      expect(rental.errors[:owned_until]).to be_present

      rental.indefinite = "1"
      expect(rental).to be_valid
      rental.indefinite = "0"
      expect(rental).not_to be_valid
    end

    it "does not require owned_until for await_payment" do
      expect(build(:locker_rental, :await_payment, owned_until: nil)).to be_valid
    end

    it "sets cancelled_at on validation when cancelled (before_validation)",
      mutant_expression: ["LockerRental#set_cancellation_date", "LockerRental"] do
      rental = create(:locker_rental, :active)
      rental.update!(state: :cancelled)
      expect(rental.cancelled_at).to be_present
    end

    it "records cancelled_at once and keeps it through later saves of the cancelled rental",
      mutant_expression: ["LockerRental#set_cancellation_date", "LockerRental"] do
      rental = create(:locker_rental, :active, owned_until: 1.month.from_now)
      rental.update!(state: :cancelled)
      recorded = rental.cancelled_at
      travel_to(2.days.from_now) { rental.update!(contacted_for_clearance: true) }
      expect(rental.reload.cancelled_at).to be_within(1.second).of(recorded)
    end

    it "records a new cancelled_at when a returned rental is cancelled again",
      mutant_expression: ["LockerRental#set_cancellation_date", "LockerRental"] do
      rental = create(:locker_rental, :await_payment)
      rental.update!(state: :cancelled)
      first = rental.cancelled_at
      rental.update!(state: :await_payment)
      travel_to(2.days.from_now) { rental.update!(state: :cancelled) }
      expect(rental.cancelled_at).to be > first + 1.day
    end

    # staff or an admin may take a cancelled rental straight to active (cash paid at the desk)
    it "keeps a cancelled rental cancelled unless it goes to awaiting payment, or to active by staff or admin" do
      rental = create(:locker_rental, :active)
      rental.update!(state: :cancelled)
      expect(rental.reload.update(state: :active)).to be(false)
      expect(rental.errors[:state]).to be_present
      expect(rental.reload.update(state: :active, decided_by: create(:user))).to be(false)
      %i[staff admin].each do |role|
        expect(rental.reload.update(state: :active, decided_by: create(:user, role))).to be(true), role.to_s
        rental.update!(state: :cancelled)
      end
      expect(rental.reload.update(state: :reviewing)).to be(false)
      expect(rental.reload.update(state: :await_payment)).to be(true)
    end

    it "blocks two reserving rentals on the same locker, but not a cancelled one" do
      locker = create(:locker)
      create(:locker_rental, :active, locker: locker)
      dupe = build(:locker_rental, :await_payment, locker: locker)
      expect(dupe).not_to be_valid
      expect(dupe.errors[:locker]).to be_present

      create(:locker_rental, :active, locker: create(:locker)).tap do |r|
        r.update!(state: :cancelled)
      end
      cancelled_locker = LockerRental.cancelled.first.locker
      expect(build(:locker_rental, :active, locker: cancelled_locker)).to be_valid
    end

    it "allows only one reviewing/await_payment request per user on create",
      mutant_expression: ["LockerRental#only_one_request_per_user", "LockerRental"] do
      user = create(:user)
      create(:locker_rental, :reviewing, rented_by: user)
      second = build(:locker_rental, :reviewing, rented_by: user)
      expect(second).not_to be_valid
      expect(second.errors[:rented_by]).to include("already has a request under review")
    end

    it "lets a user with only an active rental request another",
      mutant_expression: ["LockerRental#only_one_request_per_user", "LockerRental"] do
      user = create(:user)
      create(:locker_rental, :active, rented_by: user)
      expect(build(:locker_rental, :reviewing, rented_by: user)).to be_valid
    end

    it "requires course, section and team for student requests" do
      rental = build(:locker_rental, :student)
      expect(rental).not_to be_valid
      expect(rental.errors.attribute_names).to include(:course_name, :section_name, :team_name)

      CourseName.find_or_create_by!(name: "GNG1103")
      rental = build(:locker_rental, :student, :with_section_information)
      expect(rental).to be_valid
    end

    it "squishes a non-nil specifier when it is read" do
      rental = LockerRental.new(specifier: "  a   b ")
      expect(rental.specifier).to eq("a b")
      expect(LockerRental.new.specifier).to be_nil
    end
  end

  describe "scopes" do
    let!(:reviewing) { create(:locker_rental, :reviewing) }
    let!(:awaiting) { create(:locker_rental, :await_payment) }
    let!(:active) { create(:locker_rental, :active) }
    let!(:cancelled) { create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) } }

    it ".pending is reviewing + await_payment" do
      expect(LockerRental.pending).to contain_exactly(reviewing, awaiting)
    end

    it ".reserves_locker is await_payment + active" do
      expect(LockerRental.reserves_locker).to contain_exactly(awaiting, active)
    end

    it ".assigned is active only" do
      expect(LockerRental.assigned).to contain_exactly(active)
    end

    it ".not_cancelled excludes only cancelled" do
      expect(LockerRental.not_cancelled).to contain_exactly(reviewing, awaiting, active)
    end

    it "instance predicates agree with the scopes" do
      expect([reviewing, awaiting, active, cancelled].map(&:pending?)).to eq([true, true, false, false])
      expect([reviewing, awaiting, active, cancelled].map(&:reserves_locker?)).to eq([false, true, true, false])
    end
  end

  describe "#indefinite?" do
    it "is true only for an active rental without an end date" do
      expect(build(:locker_rental, :active, owned_until: nil)).to be_indefinite
      expect(build(:locker_rental, :active, owned_until: 1.month.from_now)).not_to be_indefinite
      expect(build(:locker_rental, owned_until: nil)).not_to be_indefinite
    end
  end

  describe "#expired? / #expired_since / #overdue?" do
    it "is expired only when active, dated, and past owned_until" do
      expect(build(:locker_rental, :active, owned_until: 1.minute.ago).expired?).to be true
      expect(build(:locker_rental, :active, owned_until: 1.minute.from_now).expired?).to be false
      expect(build(:locker_rental, :active, owned_until: nil).expired?).to be_falsey
      expect(build(:locker_rental, :await_payment, owned_until: 1.day.ago).expired?).to be false
    end

    it "expired_since is owned_until when expired, cancelled_at wins, nil otherwise" do
      owned = 3.days.ago
      expect(build(:locker_rental, :active, owned_until: owned).expired_since).to be_within(1.second).of(owned)
      expect(build(:locker_rental, :active, owned_until: 1.day.from_now).expired_since).to be_nil
      cancelled_at = 2.days.ago
      rental = build(:locker_rental, :active, owned_until: owned, cancelled_at: cancelled_at)
      expect(rental.expired_since).to be_within(1.second).of(cancelled_at)
    end

    it "is overdue only when expired for more than a week" do
      expect(build(:locker_rental, :active, owned_until: 8.days.ago).overdue?).to be true
      expect(build(:locker_rental, :active, owned_until: 6.days.ago).overdue?).to be false
      expect(build(:locker_rental, :active, owned_until: 1.day.from_now).overdue?).to be_falsey
    end
  end

  describe "#record_payment (Shopify paid activation)",
    mutant_expression: ["LockerRental#record_payment", "LockerRental#activate_for_payment",
                        "LockerRental#renter_eligible?", "LockerRental::HeldPayments#unpayable_reason",
                        "LockerRental::HeldPayments#new_payment_status",
                        "LockerRental::HeldPayments#record_held_payment",
                        "LockerRental::HeldPayments#report_held_payment"] do
    def pay(rental, id: "5001", **opts)
      rental.record_payment(shopify_order_id: id, **opts)
    end

    it "holds the payment as not_activatable when a simultaneous assignment takes the locker first" do
      other = create(:locker_rental, :active)
      rental = create(:locker_rental, locker: other.locker)
      allow_any_instance_of(described_class).to receive(:valid?).and_return(true)

      payment = nil
      expect { payment = pay(rental, id: "race-1") }.not_to raise_error

      expect(payment).to have_attributes(status: "held", hold_reason: "not_activatable")
      expect(rental.reload).to be_reviewing
    end

    it "activates an await_payment rental, defaults owned_until, stamps paid_at, mails locker_assigned" do
      rental = create(:locker_rental, :await_payment)
      rental.update_column(:owned_until, nil)
      rental.reload
      ActionMailer::Base.deliveries.clear

      freeze = Time.utc(2026, 10, 20, 12, 0, 0)
      payment = nil
      travel_to(freeze) do
        perform_enqueued_jobs { payment = pay(rental, paid_at: freeze, amount: "12.50", currency: "CAD") }
      end

      rental.reload
      expect(rental.state).to eq("active")
      expect(rental.owned_until.utc.iso8601(6)).to eq("2027-01-01T04:59:59.999999Z")
      expect(rental.paid_at).to eq(freeze)
      expect(payment).to have_attributes(
        status: "applied", hold_reason: nil, shopify_order_id: "5001", amount: BigDecimal("12.50"),
        currency: "CAD", paid_at: freeze, locker_rental_id: rental.id
      )
      expect(payment.resolved_at).to be_present
      expect(ActionMailer::Base.deliveries.map(&:subject)).to eq(
        ["Locker #{rental.locker.specifier} has been assigned for you"]
      )
      expect(ActionMailer::Base.deliveries.first.to).to eq([rental.rented_by.email])
    end

    it "keeps an existing owned_until and, for an already active rental, records an applied payment (no mail, no state change)" do
      rental = create(:locker_rental, :active, owned_until: 10.days.from_now)
      owned = rental.owned_until
      ActionMailer::Base.deliveries.clear

      payment = nil
      perform_enqueued_jobs { payment = pay(rental) }

      rental.reload
      expect(rental.state).to eq("active")
      expect(rental.owned_until).to be_within(1.second).of(owned)
      expect(rental.paid_at).to be_present
      expect(payment).to be_applied
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "keeps the end date an awaiting rental already has when its payment activates it" do
      rental = create(:locker_rental, :await_payment, owned_until: Time.zone.local(2027, 4, 30).end_of_day)
      travel_to(Time.zone.local(2026, 10, 20, 12)) { pay(rental) }

      expect(rental.reload).to be_active
      expect(rental.owned_until.utc.iso8601(6)).to eq("2027-05-01T03:59:59.999999Z")
    end

    it "leaves the rental it could not activate as stored, also in memory" do
      rental = create(:locker_rental, :reviewing)
      pay(rental)

      expect(rental).to have_attributes(state: "reviewing", owned_until: nil)
      expect(rental).not_to be_changed
    end

    it "holds (not_activatable) instead of raising when the rental cannot be valid, e.g. no locker; nothing is mailed" do
      rental = create(:locker_rental, :reviewing)
      payment = nil
      expect { perform_enqueued_jobs { payment = pay(rental) } }.not_to raise_error
      expect(payment).to have_attributes(status: "held", hold_reason: "not_activatable", resolved_at: nil)
      expect(rental.reload.state).to eq("reviewing")
      expect(rental.paid_at).to be_nil # only an applied payment moves the display-only paid_at
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "leaves paid_at alone for every held payment (cancelled rental, ineligible renter), so the renter never sees Paid on" do
      cancelled = create(:locker_rental, :active)
      cancelled.update!(state: :cancelled)
      pay(cancelled, paid_at: Time.utc(2026, 10, 20))
      expect(cancelled.reload.paid_at).to be_nil

      active = create(:locker_rental, :active)
      active.rented_by.deactivate!
      pay(described_class.find(active.id), id: "x2", paid_at: Time.utc(2026, 10, 20))
      expect(active.reload.paid_at).to be_nil
    end

    it "holds a payment for a cancelled rental (rental_cancelled) and leaves it cancelled" do
      rental = create(:locker_rental, :active)
      rental.update!(state: :cancelled)
      payment = pay(rental)
      expect(payment).to have_attributes(status: "held", hold_reason: "rental_cancelled")
      expect(rental.reload).to be_cancelled
    end

    it "holds (renter_ineligible) for a deactivated, a soft-deleted and a deactivated + soft-deleted renter" do
      {
        deactivated: ->(u) { u.deactivate! },
        soft_deleted: ->(u) { u.update_columns(deleted: true) },
        both: ->(u) { u.deactivate!; u.update_columns(deleted: true) }
      }.each_with_index do |(label, change), i|
        rental = create(:locker_rental, :await_payment)
        change.call(rental.rented_by)
        rental = described_class.find(rental.id)
        payment = pay(rental, id: "6#{i}")
        expect(payment).to have_attributes(status: "held", hold_reason: "renter_ineligible"), label.to_s
        expect(rental.reload.state).to eq("await_payment")
      end
    end

    describe "a second payment on an already active, already paid rental" do
      it "is held as already_paid (a duplicate charge), reported, and does not touch the rental" do
        rental = create(:locker_rental, :await_payment)
        pay(rental, id: "first", paid_at: Time.utc(2026, 10, 1))
        active = described_class.find(rental.id)
        expect(active).to be_active

        reports = []
        allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
        duplicate = pay(active, id: "second", paid_at: Time.utc(2026, 10, 2))

        expect(duplicate).to have_attributes(status: "held", hold_reason: "already_paid", resolved_at: nil)
        expect(reports.size).to eq(1)
        expect(reports.first.last[:context]).to include(hold_reason: "already_paid")
        expect(rental.reload.paid_at).to eq(Time.utc(2026, 10, 1)) # only an applied payment moves it
        expect(described_class.with_held_payment).to contain_exactly(rental)
      end

      it "is not a duplicate for a renewal: the rental goes through await_payment, so its payment is applied" do
        rental = create(:locker_rental, :await_payment)
        pay(rental, id: "term-1")
        renewing = described_class.find(rental.id)
        renewing.update!(state: :await_payment, owned_until: 5.months.from_now)
        expect(pay(described_class.find(rental.id), id: "term-2")).to be_applied
        expect(rental.reload).to be_active
      end

      it "treats a legacy paid rental (paid_at, no payment rows) as already paid: its next payment is a duplicate" do
        legacy = create(:locker_rental, :active)
        legacy.update_columns(paid_at: Time.utc(2026, 5, 20))
        expect(pay(described_class.find(legacy.id), id: "after-legacy")).to have_attributes(status: "held", hold_reason: "already_paid")
        expect(legacy.reload.paid_at).to eq(Time.utc(2026, 5, 20))
      end

      it "a legacy rental (paid_at, no payment rows) holds BOTH duplicate orders as already_paid: a held row does not switch it off" do
        legacy = create(:locker_rental, :active)
        legacy.update_columns(paid_at: Time.utc(2026, 5, 20))
        first = pay(described_class.find(legacy.id), id: "dup-1")
        second = pay(described_class.find(legacy.id), id: "dup-2")
        expect([first, second]).to all(have_attributes(status: "held", hold_reason: "already_paid"))
        expect(legacy.reload.paid_at).to eq(Time.utc(2026, 5, 20))
      end

      it "a legacy paid_at no longer counts once the rental has payment rows (its own applied one decides)" do
        rental = create(:locker_rental, :await_payment)
        rental.update_columns(paid_at: Time.utc(2026, 5, 20)) # e.g. last term's value on a renewal
        expect(pay(described_class.find(rental.id), id: "renewal")).to be_applied
      end

      it "is never applied by settle_held_payments!" do
        rental = create(:locker_rental, :active)
        create(:locker_payment, locker_rental: rental)
        rental.update_columns(paid_at: Time.utc(2026, 10, 1)) # an applied payment stamps paid_at
        duplicate = pay(rental, id: "dup")
        expect(duplicate.hold_reason).to eq("already_paid")
        expect(rental.settle_held_payments!(by: create(:user, :staff))).to eq(0)
        expect(duplicate.reload).to be_held
      end

      it "an active rental with no applied payment yet (staff-assigned) still applies its first payment" do
        rental = create(:locker_rental, :active)
        expect(pay(rental)).to be_applied
      end
    end

    it "holds a payment for an ACTIVE rental of an ineligible renter without touching the state" do
      rental = create(:locker_rental, :active)
      rental.rented_by.deactivate!
      rental = described_class.find(rental.id)
      expect(pay(rental)).to be_held
      expect(rental.reload).to be_active
      expect(described_class.with_held_payment).to contain_exactly(rental)
    end

    it "is a no-op for a duplicate order id: same row, no second mail, paid_at not moved, no second report" do
      rental = create(:locker_rental, :await_payment)
      first = Time.utc(2026, 10, 20, 12)
      perform_enqueued_jobs { pay(rental, paid_at: first) }
      ActionMailer::Base.deliveries.clear

      expect(Rails.error).not_to receive(:report)
      again = nil
      perform_enqueued_jobs { again = pay(described_class.find(rental.id), paid_at: first + 1.hour) }

      expect(again).to be_nil
      expect(LockerPayment.where(shopify_order_id: "5001").count).to eq(1)
      expect(rental.reload.paid_at).to eq(first)
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "stamps paid_at with ONE statement (UPDATE ... RETURNING), no extra read" do
      rental = create(:locker_rental, :active)
      statements = capture_queries(ignore: %w[SCHEMA], cached: true) { rental.stamp_paid_at(Time.utc(2026, 10, 1)) }
        .grep(/locker_rentals/)
      expect(statements.size).to eq(1)
      expect(statements.first).to match(/GREATEST\(paid_at, .*RETURNING paid_at/)
      expect(rental.paid_at).to eq(Time.utc(2026, 10, 1))
    end

    it "keeps the latest paid_at (one SQL GREATEST update, never the in-memory value)" do
      rental = create(:locker_rental, :active)
      pay(rental, id: "a", paid_at: Time.utc(2026, 10, 20))
      stale = described_class.find(rental.id) # holds the old in-memory paid_at
      described_class.find(rental.id).stamp_paid_at(Time.utc(2026, 11, 1))
      stale.stamp_paid_at(Time.utc(2026, 9, 1)) # an older value, from a stale instance, must not win
      expect(rental.reload.paid_at).to eq(Time.utc(2026, 11, 1))
      expect(stale.paid_at).to eq(Time.utc(2026, 11, 1))
    end

    it "reports each new held payment exactly once, with ids only, after commit" do
      rental = create(:locker_rental, :await_payment)
      rental.rented_by.deactivate!
      rental = described_class.find(rental.id)

      reports = []
      allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
      payment = pay(rental)
      pay(described_class.find(rental.id)) # replay

      expect(reports.size).to eq(1)
      error, opts = reports.first
      expect(error).to be_a(LockerPayment::Held)
      expect(opts).to include(
        handled: true,
        context: { locker_payment_id: payment.id, locker_rental_id: rental.id, user_id: rental.rented_by_id, hold_reason: "renter_ineligible" }
      )
      expect(error.message).not_to include(rental.rented_by.email)
    end

    it "does not report an applied payment" do
      expect(Rails.error).not_to receive(:report)
      pay(create(:locker_rental, :await_payment))
    end

    it "applies nothing and sends nothing when the surrounding transaction rolls back" do
      rental = create(:locker_rental, :await_payment)
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs do
        described_class.transaction do
          pay(rental)
          raise ActiveRecord::Rollback
        end
      end
      expect(rental.reload).to be_await_payment
      expect(LockerPayment.count).to eq(0)
      expect(ActionMailer::Base.deliveries).to be_empty
    end
  end

  describe ".with_held_payment" do
    it "lists rentals having at least one held payment, once each, whatever their state" do
      held_twice = create(:locker_rental, :active)
      resolved = create(:locker_rental, :active)
      none = create(:locker_rental, :active)
      cancelled = create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) }
      [[held_twice, "1"], [held_twice, "2"], [cancelled, "3"], [resolved, "4"]].each do |rental, id|
        rental.record_payment(shopify_order_id: id)
      end
      held_twice.rented_by.deactivate!
      described_class.find(held_twice.id).record_payment(shopify_order_id: "5")
      described_class.find(held_twice.id).record_payment(shopify_order_id: "6")
      resolved_payment = resolved.locker_payments.first
      resolved_payment.update_columns(status: "held", hold_reason: "not_activatable", resolved_at: nil)
      resolved_payment.resolve!("dismissed", by: create(:user, :staff))

      expect(described_class.with_held_payment).to contain_exactly(held_twice, cancelled)
      expect(none.locker_payments).to be_empty
    end
  end

  describe "#stamp_paid_at" do
    it "clears the query cache: a cached read in the same request sees the new paid_at" do
      rental = create(:locker_rental, :active)
      time = Time.utc(2026, 10, 20, 12)
      described_class.cache do
        expect(described_class.find(rental.id).paid_at).to be_nil # cached now
        rental.stamp_paid_at(time)
        expect(rental.paid_at).to eq(time)
        expect(described_class.find(rental.id).paid_at).to eq(time)
      end
    end
  end

  describe "malformed amounts reported by record_payment, after commit",
    mutant_expression: ["LockerRental#report_malformed_amounts", "LockerRental"] do
    let(:reports) { [] }

    before { allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] } }

    it "reports each malformed figure of a new payment once the commit is done, with ids only; a replay reports nothing" do
      rental = create(:locker_rental, :await_payment)
      payment = rental.record_payment(shopify_order_id: "m-1", malformed_amounts: ["order total"])
      expect(payment).to be_applied
      expect(reports.map { |e, _| e }).to all(be_a(LockerPayment::MalformedPaymentAmount))
      expect(reports.size).to eq(1)
      expect(reports.first.last).to include(context: { locker_rental_id: rental.id, shopify_order_id: "m-1" })

      reports.clear
      expect(described_class.find(rental.id).record_payment(shopify_order_id: "m-1", malformed_amounts: ["order total"])).to be_nil
      expect(reports).to be_empty
    end

    it "is reported by record_payment itself, so a caller that dies right after the commit loses nothing" do
      rental = create(:locker_rental, :await_payment)
      expect do
        rental.record_payment(shopify_order_id: "m-2", malformed_amounts: ["locker line amount"])
        raise "process died after the commit"
      end.to raise_error("process died after the commit")
      expect(reports.size).to eq(1)
    end

    it "reports nothing when the payment's transaction rolls back" do
      rental = create(:locker_rental, :await_payment)
      described_class.transaction do
        rental.record_payment(shopify_order_id: "m-3", malformed_amounts: ["order total"])
        raise ActiveRecord::Rollback
      end
      expect(reports).to be_empty
    end
  end

  describe "#locker_line_amount",
    mutant_expression: ["LockerRental#locker_line_amount", "LockerRental#line_discount",
                        "LockerRental#locker_line_matcher"] do
    let(:rental) { create(:locker_rental, :await_payment) }
    let(:title) { "TEST locker on #{Rails.env} environment." }

    it "is the locker line only (price x quantity - discount), never the order's other lines" do
      lines = [{ "title" => title, "price" => "20.00", "quantity" => 2, "total_discount" => "5.00" },
               { "title" => "1 Day Membership", "price" => "7.00", "quantity" => 1 }]
      expect(rental.locker_line_amount(lines)).to eq(BigDecimal("35.00"))
    end

    it "subtracts discount_allocations (summed), and uses the legacy total_discount only when allocations are absent" do
      allocations = [{ "amount" => "3.00", "discount_application_index" => 0 }, { "amount" => "2.00", "discount_application_index" => 1 }]
      with_both = { "title" => title, "price" => "20.00", "quantity" => 1, "total_discount" => "5.00", "discount_allocations" => allocations }
      expect(rental.locker_line_amount([with_both])).to eq(BigDecimal("15.00")) # not 10.00: the same discount twice
      expect(rental.locker_line_amount([with_both.merge("discount_allocations" => [])])).to eq(BigDecimal("20.00"))
      expect(rental.locker_line_amount([with_both.except("discount_allocations")])).to eq(BigDecimal("15.00"))
      expect { rental.locker_line_amount([with_both.merge("discount_allocations" => [{ "amount" => "x" }])]) }.to raise_error(ArgumentError)
      # an entry that is not a Hash, or has no amount, is malformed too (never silently counted as 0)
      ["5.00", nil, 5, [], {}, { "amount" => nil }, { "amount" => "" }, { "code" => "X" }].each do |bad|
        expect { rental.locker_line_amount([with_both.merge("discount_allocations" => [bad])]) }.to raise_error(ArgumentError), bad.inspect
      end
    end

    it "uses the legacy total_discount when discount_allocations is not an array" do
      line = { "title" => title, "price" => "20.00", "quantity" => 1, "total_discount" => "5.00",
               "discount_allocations" => {} }
      expect(rental.locker_line_amount([line])).to eq(BigDecimal("15.00"))
    end

    it "names a malformed discount allocation in the error: one that is not a Hash, or has no amount" do
      [{ "code" => "X" }, [], { "amount" => "" }].each do |bad|
        line = { "title" => title, "price" => "20.00", "quantity" => 1, "discount_allocations" => [bad] }
        expect { rental.locker_line_amount([line]) }
          .to raise_error(ArgumentError, "malformed discount allocation"), bad.inspect
      end
    end

    it "builds the expected line once, whatever the number of lines" do
      lines = Array.new(5) { { "title" => "other", "price" => "1.00", "quantity" => 1 } } << { "title" => title, "price" => "9.00", "quantity" => 1 }
      expect(rental).to receive(:shopify_draft_order_line_items).once.and_call_original
      expect(rental.locker_line_amount(lines)).to eq(BigDecimal("9.00"))
    end

    it "is nil when no line is recognisably the locker, or there are no lines" do
      expect(rental.locker_line_amount([{ "title" => "1 Day Membership", "price" => "7.00", "quantity" => 1 }])).to be_nil
      expect(rental.locker_line_amount(nil)).to be_nil
      expect(rental.locker_line_amount("nope")).to be_nil
      expect(rental.locker_line_amount([])).to be_nil
    end

    it "raises ArgumentError for a malformed or out-of-range figure" do
      expect { rental.locker_line_amount([{ "title" => title, "price" => "abc", "quantity" => 1 }]) }.to raise_error(ArgumentError)
      expect { rental.locker_line_amount([{ "title" => title, "price" => "1e12", "quantity" => 1 }]) }.to raise_error(ArgumentError)
      expect { rental.locker_line_amount([{ "title" => title, "price" => "5", "quantity" => "x" }]) }.to raise_error(ArgumentError)
    end

    it "recognises the production line by its variant" do
      allow(Rails.env).to receive(:production?).and_return(true)
      rental.locker.locker_size.update_columns(shopify_gid: "gid://shopify/ProductVariant/4455")
      lines = [{ "variant_id" => 4455, "price" => "30.00", "quantity" => 1 }, { "variant_id" => 9, "price" => "3.00", "quantity" => 1 }]
      expect(rental.locker_line_amount(lines)).to eq(BigDecimal("30.00"))
    end
  end

  describe "#settle_held_payments! when a concurrent refund wins",
           mutant_expression: ["LockerRental#settle_held_payments!",
                               "LockerRental::HeldPayments#settle_held_payments!"] do
    it "tries the next curable payment and still applies at most one" do
      rental = create(:locker_rental, :active)
      staff = create(:user, :staff)
      first = create(:locker_payment, :held, locker_rental: rental, paid_at: Time.utc(2026, 10, 1))
      second = create(:locker_payment, :held, locker_rental: rental, paid_at: Time.utc(2026, 10, 2))
      third = create(:locker_payment, :held, locker_rental: rental, paid_at: Time.utc(2026, 10, 3))
      raced = false
      allow_any_instance_of(LockerPayment).to receive(:mark_applied!).and_wrap_original do |original, *args, **kw|
        unless raced
          raced = true
          LockerPayment.where(id: first.id).update_all(status: "refunded", resolved_at: Time.current) # another connection
        end
        original.call(*args, **kw)
      end

      expect(rental.settle_held_payments!(by: staff)).to eq(1)
      expect([first, second, third].map { |p| p.reload.status }).to eq(%w[refunded applied held])
    end
  end

  describe "#settle_held_payments!",
           mutant_expression: ["LockerRental#settle_held_payments!",
                               "LockerRental::HeldPayments#settle_held_payments!"] do
    let(:rental) { create(:locker_rental, :active) }
    let(:staff) { create(:user, :staff) }

    it "applies at most ONE held payment, the oldest it can cure; the others stay held (duplicates stay visible)" do
      newer = create(:locker_payment, :held, locker_rental: rental, hold_reason: "not_activatable", paid_at: Time.utc(2026, 10, 2))
      older = create(:locker_payment, :held, locker_rental: rental, hold_reason: "renter_ineligible", paid_at: Time.utc(2026, 10, 1))
      cancelled = create(:locker_payment, :held, locker_rental: rental, hold_reason: "rental_cancelled", paid_at: Time.utc(2026, 9, 1))

      expect(rental.settle_held_payments!(by: staff)).to eq(1)
      expect([older, newer, cancelled].map { |p| p.reload.status }).to eq(%w[applied held held])
      expect(older.resolved_by).to eq(staff)
      expect(older.hold_reason).to eq("renter_ineligible") # kept as history
      expect(rental.reload.paid_at).to eq(Time.utc(2026, 10, 1)) # an applied payment moves the display value

      expect(rental.settle_held_payments!(by: staff)).to eq(1) # a second assignment applies the next one, never both at once
      expect(newer.reload).to be_applied
      expect(cancelled.reload).to be_held
      expect(rental.settle_held_payments!(by: staff)).to eq(0)
    end
  end

  describe "state transition mail (delivered outcome)" do
    def mails
      ActionMailer::Base.deliveries
    end

    it "mails ceed@ on creation as reviewing, and makerlab@ for GNG students" do
      perform_enqueued_jobs { create(:locker_rental, :reviewing).notify_after_commit }
      expect(mails.map { |m| [m.to, m.subject] }).to eq([[["ceed@uottawa.ca"], "New locker request"]])

      mails.clear
      CourseName.find_or_create_by!(name: "GNG1103")
      perform_enqueued_jobs { create(:locker_rental, :student, :with_section_information).notify_after_commit }
      expect(mails.map { |m| [m.to, m.subject] })
        .to eq([[["makerlab@uottawa.ca"], "New locker request for a GNG project"]])
    end

    it "mails checkout, assigned and cancelled across a full lifecycle, one mail each" do
      rental = create(:locker_rental, :reviewing)
      locker = create(:locker)
      user = rental.rented_by
      mails.clear

      perform_enqueued_jobs do
        rental.update!(state: :await_payment, locker: locker, decided_by: create(:user))
        rental.notify_after_commit
      end
      perform_enqueued_jobs do
        rental.update!(state: :active, owned_until: 1.month.from_now)
        rental.notify_after_commit
      end
      perform_enqueued_jobs do
        rental.update!(state: :cancelled)
        rental.notify_after_commit
      end

      expect(mails.map(&:to)).to all(eq([user.email]))
      expect(mails.map(&:subject)).to eq(
        [
          "Your locker rental for locker #{locker.specifier} is ready for checkout",
          "Locker #{locker.specifier} has been assigned for you",
          "Your locker rental for locker #{locker.specifier} has been cancelled"
        ]
      )
    end

    it "sends nothing by saving alone: no callback mails" do
      rental = nil
      perform_enqueued_jobs do
        rental = create(:locker_rental, :await_payment)
        rental.update!(state: :active)
        rental.update!(locker: create(:locker))
        rental.update!(state: :cancelled)
      end
      expect(mails).to be_empty
    end

    it "sends no mail when state does not change (note edit)" do
      rental = create(:locker_rental, :active)
      mails.clear
      perform_enqueued_jobs do
        rental.update!(notes: "hi", staff_notes: "yo")
        rental.notify_after_commit
      end
      expect(mails).to be_empty
    end

    it "sends the moved mail for an active locker or date change, not for a non-active one" do
      rental = create(:locker_rental, :active, owned_until: 2.months.from_now)
      other_locker = create(:locker)
      mails.clear

      perform_enqueued_jobs do
        rental.update!(locker: other_locker)
        rental.notify_after_commit
      end
      expect(mails.map(&:subject)).to eq(["Your locker rental for Locker #{other_locker.specifier} has been modified"])

      mails.clear
      perform_enqueued_jobs do
        rental.update!(owned_until: 3.months.from_now)
        rental.notify_after_commit
      end
      expect(mails.size).to eq(1)

      awaiting = create(:locker_rental, :await_payment)
      mails.clear
      perform_enqueued_jobs do
        awaiting.update!(locker: create(:locker))
        awaiting.notify_after_commit
      end
      expect(mails).to be_empty
    end

    it "never builds a moved mail for an active rental without a locker: clearing the locker is refused and nothing is sent" do
      rental = create(:locker_rental, :active, owned_until: 2.months.from_now)
      locker = rental.locker
      mails.clear

      perform_enqueued_jobs do
        expect(rental.update(locker: nil)).to be(false)
        expect(rental.errors[:locker]).to be_present
      end

      expect(mails).to be_empty
      expect(rental.reload.locker).to eq(locker)
    end

    %w[en fr].each do |locale|
      it "delivers the moved mail in #{locale} to a renter who saved #{locale}" do
        rental = create(:locker_rental, :active, owned_until: 2.months.from_now)
        rental.rented_by.update!(locale: locale)
        other_locker = create(:locker)
        mails.clear

        perform_enqueued_jobs do
          rental.update!(locker: other_locker)
          rental.notify_after_commit
        end

        expected = locale == "fr" ? "Votre location du casier #{other_locker.specifier} a été modifiée" : "Your locker rental for Locker #{other_locker.specifier} has been modified"
        expect(mails.map(&:subject)).to eq([expected])
        expect(mails.first.body.encoded).to include(other_locker.specifier)
      end
    end

    it "does not send the moved mail in addition when state changes to active" do
      rental = create(:locker_rental, :await_payment)
      mails.clear
      perform_enqueued_jobs do
        rental.update!(state: :active)
        rental.notify_after_commit
      end
      expect(mails.size).to eq(1)
      expect(mails.first.subject).to match(/has been assigned for you/)
    end

    describe "#notify_after_commit and transactions" do
      it "delivers only after the outermost transaction commits" do
        rental = create(:locker_rental, :await_payment)
        mails.clear
        perform_enqueued_jobs do
          described_class.transaction do
            rental.update!(state: :active)
            rental.notify_after_commit
            expect(enqueued_jobs).to be_empty
          end
        end
        expect(mails.map(&:subject)).to eq(["Locker #{rental.locker.specifier} has been assigned for you"])
      end

      it "sends nothing when the transaction rolls back" do
        rental = create(:locker_rental, :await_payment)
        mails.clear
        perform_enqueued_jobs do
          described_class.transaction do
            rental.update!(state: :active)
            rental.notify_after_commit
            raise ActiveRecord::Rollback
          end
        end
        expect(mails).to be_empty
        expect(rental.reload).to be_await_payment
      end

      it "sends nothing when only a savepoint inside the transaction rolls back" do
        rental = create(:locker_rental, :await_payment)
        mails.clear
        perform_enqueued_jobs do
          described_class.transaction do
            described_class.transaction(requires_new: true) do
              rental.update!(state: :active)
              rental.notify_after_commit
              raise ActiveRecord::Rollback
            end
          end
        end
        expect(mails).to be_empty
      end
    end
  end

  describe "Shopify draft order sync on cancel (explicit, after commit; no callback)",
    mutant_expression: ["LockerRental#forget_draft_order_id",
                        "LockerRental::CheckoutRecords#checkout_records_of",
                        "LockerRental::CheckoutRecords#void_checkout_record",
                        "LockerRental::CheckoutRecords#pay_checkout_record", "LockerRental"] do
    it "saving alone never calls Shopify; the explicit sync destroys the draft only after a save that cancelled" do
      rental = create(:locker_rental, :await_payment)
      rental.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/5")
      expect(Payments::ShopifyAdapter::DraftRemoval).to receive(:call)
        .with("gid://shopify/DraftOrder/5", record: anything).once
        .and_return(Payments::ShopifyAdapter::DraftRemoval::Result.new(:deleted, []))
      rental.update!(notes: "x")
      expect(rental.sync_shopify_draft_order_after_commit).to be(true) # nothing cancelled: nothing to do
      rental.update!(state: :cancelled)
      expect(rental.sync_shopify_draft_order_after_commit).to be(true)
    end

    # The cancellation is committed before Shopify is called (no HTTP under the row lock), so a Shopify failure
    # cannot undo it: it is reported, the draft id is kept, and a payment that still arrives is held for staff.
    describe "when the draft order cannot be deleted" do
      let(:draft_id) { "gid://shopify/DraftOrder/1" }
      let(:rental) { create(:locker_rental, :await_payment).tap { |r| r.update_column(:shopify_draft_order_id, draft_id) } }

      def expect_cancelled_but_reported
        rental.update!(state: :cancelled)
        reports = []
        allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
        expect(rental.sync_shopify_draft_order_after_commit).to be(false)
        expect(reports.size).to eq(1)
        expect(reports.first.last[:context]).to include(locker_rental_id: rental.id)
        expect(rental.reload).to be_cancelled
        expect(rental.shopify_draft_order_id).to eq(draft_id)
        expect(rental.record_payment(shopify_order_id: "late")).to be_held # and a late payment is not lost
      end

      it "reports and keeps the draft id when the Shopify API answers 500" do
        stub_request(:post, shopify_graphql_url).to_return(status: 500, body: "boom")
        expect_cancelled_but_reported
      end

      it "reports on a transport error" do
        stub_request(:post, shopify_graphql_url).to_raise(Net::OpenTimeout)
        expect_cancelled_but_reported
      end

      it "reports on a non-200 success status" do
        stub_request(:post, shopify_graphql_url).to_return(status: 202, body: "{}", headers: ShopifyHttpHelpers::JSON_HEADERS)
        expect_cancelled_but_reported
      end

      it "reports NotConfigured with incomplete Shopify config" do
        allow(Rails.application.credentials).to receive(:dig).with(:test, :shopify).and_return({})
        expect_cancelled_but_reported
      end

      # The shared rule (Payments::ShopifyAdapter::DraftRemoval, the one JobOrder uses): a refused delete (200, userErrors, no
      # deletedId) is classified by fetching the draft.
      describe "when Shopify refuses the delete (200 with userErrors, no deletedId)" do
        let!(:fake) do
          stub_shopify_admin!.tap do |f|
            f.draft_id = draft_id
            f.delete_user_errors = [{ "field" => "id", "message" => "Draft order is locked" }]
          end
        end
        let(:reports) { [] }

        before do
          rental.update!(state: :cancelled)
          allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] }
        end

        it "a draft that is gone clears the id: success, no report" do
          fake.missing_ids << draft_id
          expect(rental.sync_shopify_draft_order_after_commit).to be(true)
          expect(rental.shopify_draft_order_id).to be_nil
          expect(rental.reload.shopify_draft_order_id).to be_nil
          expect(reports).to be_empty
        end

        it "a completed (paid) draft is nothing to remove: success, id kept as the payment record, no report" do
          fake.draft_statuses[draft_id] = "COMPLETED"
          expect(rental.sync_shopify_draft_order_after_commit).to be(true)
          expect(rental.reload.shopify_draft_order_id).to eq(draft_id)
          expect(reports).to be_empty
        end

        it "ending a PAID rental whose completed draft Shopify will not delete is not a failure" do
          paid = create(:locker_rental, :active).tap { |r| r.update_column(:shopify_draft_order_id, draft_id) }
          paid.record_payment(shopify_order_id: "paid-1")
          fake.draft_statuses[draft_id] = "COMPLETED"
          paid.update!(state: :cancelled)
          expect(paid.sync_shopify_draft_order_after_commit).to be(true)
          expect(reports).to be_empty
        end

        it "a still-open draft is the only real failure: reported (with the count and fields of Shopify's user errors), id kept, false" do
          expect(rental.sync_shopify_draft_order_after_commit).to be(false)
          expect(rental.reload.shopify_draft_order_id).to eq(draft_id)
          expect(reports.size).to eq(1)
          expect(reports.first.first).to be_a(LockerRental::DraftOrderNotDeleted)
          expect(reports.first.first.message).to include("1 user error(s) on")
          expect(reports.first.last[:context]).to include(locker_rental_id: rental.id)
        end

        it "logs Shopify's refusal against the rental" do
          logged = []
          allow(Rails.logger).to receive(:warn) { |line = nil, &block| logged << (line || block&.call).to_s }
          rental.sync_shopify_draft_order_after_commit
          expect(logged).to include("Shopify refused draft order delete (LockerRental #{rental.id}, " \
                                    "draft #{draft_id}): Draft order is locked")
        end

        it "reports (and keeps the id) when the check that follows the refusal gets no answer" do
          fake.on_query = ->(query, _vars) { fake.status = 500 if query.include?("getDraftOrder") }
          expect(rental.sync_shopify_draft_order_after_commit).to be(false)
          expect(rental.reload.shopify_draft_order_id).to eq(draft_id)
          expect(reports.size).to eq(1)
        end
      end

      it "forgets the id on a confirmed delete" do
        rental.update!(state: :cancelled)
        stub_shopify_admin!.draft_id = draft_id
        expect(rental.sync_shopify_draft_order_after_commit).to be(true)
        expect(rental.reload.shopify_draft_order_id).to be_nil
      end

      [nil, ""].each do |stored|
        it "starts a new term and cancels without a call to Shopify when the draft order id is #{stored.inspect}",
           mutant_expression: "LockerRental#sync_shopify_draft_order_after_commit" do
          fake = stub_shopify_admin!
          ended = create(:locker_rental, :active, shopify_draft_order_id: stored)
          ended.update!(state: :cancelled)
          expect(ended.sync_shopify_draft_order_after_commit).to be(true)
          ended.update!(state: :await_payment)
          expect(ended.sync_shopify_draft_order_after_commit).to be(true)
          expect(ended.old_draft_queued?).to be(false)
          expect(fake.calls).to be_empty
          expect(ended.reload.shopify_draft_order_id).to eq(stored)
        end
      end

      it "cancels without touching Shopify when there is no draft order id" do
        blank = create(:locker_rental, :await_payment)
        expect(blank.shopify_draft_order_id).to be_blank
        expect(ShopifyAPI::Clients::Graphql::Admin).not_to receive(:new)
        blank.update!(state: :cancelled)
        expect(blank.sync_shopify_draft_order_after_commit).to be(true)
        expect(blank.reload).to be_cancelled
      end
    end
  end

  describe "#state_icon / .state_icon" do
    it "maps states to font-awesome classes" do
      expect(LockerRental.state_icon("active")).to eq("fa-lock")
      expect(LockerRental.state_icon("cancelled")).to eq("fa-regular fa-clock text-danger")
      expect(LockerRental.state_icon("reviewing")).to eq("")
      expect(LockerRental.state_icon("await_payment")).to eq("")
      expect(build(:locker_rental, :active).state_icon).to eq("fa-lock")
    end
  end

  describe "Semester.current.end_of_term (owned_until defaulting)" do
    {
      "2026-01-15" => [2026, 4, 30],
      "2026-04-30" => [2026, 4, 30],
      "2026-05-01" => [2026, 8, 31],
      "2026-08-31" => [2026, 8, 31],
      "2026-09-01" => [2026, 12, 31],
      "2026-12-31" => [2026, 12, 31],
      "2027-01-01" => [2027, 4, 30]
    }.each do |today, (y, m, d)|
      it "on #{today} is #{y}-#{m}-#{d} 23:59:59.999999999 in the app time zone" do
        travel_to(Time.zone.local(*today.split("-").map(&:to_i), 12)) do
          value = Semester.current.end_of_term
          expect(value).to eq(Time.zone.local(y, m, d).end_of_day)
          expect(value.time_zone).to eq(Time.zone)
          expect(value.nsec).to eq(999_999_999)
          expect([value.hour, value.min, value.sec]).to eq([23, 59, 59])
          expect(value.utc_offset).to eq(m == 12 ? -5.hours : -4.hours)
        end
      end
    end

    it "uses the local date: late on 31 December Eastern is still the fall semester" do
      travel_to(Time.zone.local(2026, 12, 31, 22)) do # 03:00 UTC on 1 January
        expect(Semester.current.end_of_term).to eq(Time.zone.local(2026, 12, 31).end_of_day)
      end
    end

    it "is applied to the rental by record_payment when owned_until is blank" do
      rental = create(:locker_rental, :await_payment)
      rental.update_column(:owned_until, nil)
      travel_to(Time.utc(2026, 2, 10, 9)) { rental.reload.record_payment(shopify_order_id: "77") }
      expect(rental.reload.owned_until.utc.iso8601(6)).to eq("2026-05-01T03:59:59.999999Z")
    end

    it "keeps a rental that defaulted to the semester end owned until midnight Eastern on the last day" do
      rental = create(:locker_rental, :await_payment)
      rental.update_column(:owned_until, nil)
      travel_to(Time.zone.local(2026, 12, 10, 9)) { rental.reload.record_payment(shopify_order_id: "78") }
      travel_to(Time.zone.local(2026, 12, 31, 21)) { expect(rental.reload).not_to be_expired }
      travel_to(Time.zone.local(2027, 1, 1, 0, 0, 1)) { expect(rental.reload).to be_expired }
    end
  end

  describe "a deactivated renter (users.deactivated_at)",
    mutant_expression: ["LockerRental#renter_eligible?", "LockerRental"] do
    let(:renter) { create(:user) }
    let(:staff) { create(:user, :staff) }
    let(:locker) { create(:locker) }

    it "cannot be given a new rental" do
      renter.deactivate!
      rental = build(:locker_rental, rented_by: renter)
      expect(rental).not_to be_valid
      expect(rental.errors.full_messages).to include("Rented by is deactivated")
    end

    it "cannot have a reviewing rental activated or sent to payment after being deactivated" do
      rental = create(:locker_rental, rented_by: renter)
      renter.deactivate!
      rental = described_class.find(rental.id)

      rental.assign_attributes(state: :active, locker: locker, decided_by: staff, owned_until: 1.week.from_now)
      expect(rental).not_to be_valid
      expect(rental.errors[:rented_by]).to eq(["is deactivated"])

      rental = described_class.find(rental.id)
      rental.assign_attributes(state: :await_payment, locker: locker, decided_by: staff)
      expect(rental).not_to be_valid
      expect(rental.errors[:rented_by]).to eq(["is deactivated"])
    end

    it "can still be cancelled or edited (staff clean-up)" do
      rental = create(:locker_rental, rented_by: renter)
      renter.deactivate!
      rental = described_class.find(rental.id)

      expect(rental.update(notes: "called")).to be(true)
      expect(rental.update(state: :cancelled, decided_by: staff)).to be(true)
    end

    it "can still have an active rental ended while deactivated" do
      rental = create(:locker_rental, :active, rented_by: renter, locker: locker, owned_until: 1.week.from_now)
      renter.deactivate!
      rental = described_class.find(rental.id)
      expect(rental.update(state: :cancelled, decided_by: staff)).to be(true)
    end

    it "reads the renter FOR SHARE (the lock that conflicts with deactivate!'s FOR NO KEY UPDATE) when validating" do
      rental = build(:locker_rental, rented_by: renter)
      sql = capture_queries(ignore: [], cached: true) { described_class.transaction { rental.valid? } }
        .grep(/FROM "users"/)
      expect(sql.grep(/FOR SHARE/)).not_to be_empty
      expect(sql.grep(/FOR SHARE/).first).to match(/"deleted" = \$1/).and match(/"deactivated_at" IS NULL/)
    end
  end

  describe "renter eligibility (deactivated, soft-deleted, missing)",
    mutant_expression: ["LockerRental#renter_eligible?", "LockerRental"] do
    let(:staff) { create(:user, :staff) }
    let(:locker) { create(:locker) }
    let(:renter) { create(:user) }
    let(:ineligible) do
      {
        "deactivated" => ->(u) { u.deactivate! },
        "soft-deleted" => ->(u) { u.update_columns(deleted: true) },
        "deactivated and soft-deleted" => ->(u) { u.deactivate!; u.update_columns(deleted: true) }
      }
    end

    it "refuses creating a rental for each kind of ineligible renter" do
      ineligible.each do |label, change|
        user = create(:user)
        change.call(user)
        rental = described_class.new(rented_by_id: user.id)
        expect(rental).not_to be_valid, label
        expect(rental.errors[:rented_by]).to be_present
      end
    end

    it "uses the deleted message for a soft-deleted renter and the deactivated one otherwise" do
      renter.update_columns(deleted: true)
      rental = described_class.new(rented_by_id: renter.id)
      rental.valid?
      expect(rental.errors.full_messages).to include("Rented by is deleted")
    end

    it "refuses a missing renter id" do
      expect(described_class.new(rented_by_id: 0)).not_to be_valid
    end

    it "refuses moving to active / await_payment for each kind of ineligible renter, and allows cancelling" do
      ineligible.each do |label, change|
        user = create(:user)
        rental = create(:locker_rental, rented_by: user)
        change.call(user)
        rental = described_class.find(rental.id)
        expect(rental.rented_by).to be_present, "#{label}: soft-deleted renters still load"

        rental.assign_attributes(state: :active, locker: create(:locker), decided_by: staff, owned_until: 1.week.from_now)
        expect(rental).not_to be_valid, label
        rental.assign_attributes(state: :await_payment)
        expect(rental).not_to be_valid, label
        rental.assign_attributes(state: :cancelled)
        expect(rental.save).to be(true), label
      end
    end

    it "refuses reassigning rented_by_id to an ineligible renter even with no state change" do
      rental = create(:locker_rental, :active)
      gone = create(:user)
      gone.deactivate!
      rental.rented_by_id = gone.id
      expect(rental).not_to be_valid
      expect(rental.errors[:rented_by]).to eq(["is deactivated"])

      other = create(:user)
      rental.rented_by_id = other.id
      expect(rental).to be_valid
    end

    it "does not check an unrelated edit of an active rental whose renter was deactivated later" do
      rental = create(:locker_rental, :active)
      rental.rented_by.deactivate!
      rental = described_class.find(rental.id)
      expect(rental.update(notes: "kept")).to be(true)
    end

    it "loads a soft-deleted renter through the association" do
      rental = create(:locker_rental, :active)
      rental.rented_by.update_columns(deleted: true)
      expect(described_class.find(rental.id).rented_by).to be_deleted
      expect(described_class.includes(:rented_by).find(rental.id).rented_by).to be_deleted
    end
  end

  describe "#owned_until= (a picked day)",
           mutant_expression: ["LockerRental#owned_until=", "LockerRental#picked_day?"] do
    let(:rental) { build(:locker_rental) }

    def stored(value)
      rental.owned_until = value
      rental.owned_until&.utc&.iso8601(6)
    end

    it "reads a bare date string as the end of that day in Toronto" do
      expect(stored("2026-12-20")).to eq("2026-12-21T04:59:59.999999Z")
    end

    it "reads a Date as the end of that day in Toronto, in summer time too" do
      expect(stored(Date.new(2026, 7, 31))).to eq("2026-08-01T03:59:59.999999Z")
    end

    it "keeps the time of a value that has one" do
      expect(stored("2026-12-20 10:15:00")).to eq("2026-12-20T15:15:00.000000Z")
      expect(stored("2026-12-20T00:00:00-05:00")).to eq("2026-12-20T05:00:00.000000Z")
      expect(stored(Time.zone.local(2026, 12, 20, 0, 0))).to eq("2026-12-20T05:00:00.000000Z")
      expect(stored(DateTime.new(2026, 12, 20, 9, 30, 0, "-05:00"))).to eq("2026-12-20T14:30:00.000000Z")
    end

    it "keeps the stored time when the picked day is the day the rental already ends on" do
      rental = create(:locker_rental, :active)
      rental.update_column(:owned_until, Time.zone.local(2026, 12, 20, 0, 0))
      rental.owned_until = "2026-12-20"
      expect(rental).not_to be_owned_until_changed
      rental.owned_until = Date.new(2026, 12, 21)
      expect(rental.owned_until.utc.iso8601(6)).to eq("2026-12-22T04:59:59.999999Z")
    end

    it "keeps a blank or missing date empty" do
      expect([stored(nil), stored("")]).to eq([nil, nil])
    end

    it "leaves no end date for a picked day the datetime cast cannot read" do
      expect(stored("2026-13-01")).to be_nil
    end

    it "rolls an impossible day over as the datetime cast does, to the end of that later day" do
      expect(stored("2026-02-31")).to eq("2026-03-04T04:59:59.999999Z")
    end

    it "keeps a rental picked to end on a day owned that evening and expired from the next midnight" do
      rental = create(:locker_rental, :active, owned_until: "2026-12-20")
      travel_to(Time.zone.local(2026, 12, 20, 21, 0)) { expect(rental).not_to be_expired }
      travel_to(Time.zone.local(2026, 12, 21, 0, 0)) { expect(rental).to be_expired }
    end

    it "announces the expiry of a rental picked to end on a day at the first notice run after that day" do
      rental = create(:locker_rental, :active, owned_until: "2026-12-20")
      expect(described_class.expiry_notice_due(Time.zone.local(2026, 12, 20, 8, 30))).not_to include(rental)
      expect(described_class.expiry_notice_due(Time.zone.local(2026, 12, 21, 8, 30))).to include(rental)
    end
  end
end
