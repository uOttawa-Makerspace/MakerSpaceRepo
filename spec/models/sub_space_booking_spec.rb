# frozen_string_literal: true

require "rails_helper"

# Characterization spec for the SubSpaceBooking model.
# Pins the exact validation surface: presence checks, the time order, and the
# past-date rule (a booking may not be created or moved to start in the
# past). There is NO overlap rule (overlap is intended); probes through
# controller flows pinned those consequences separately.

RSpec.describe SubSpaceBooking, :booking_clock, type: :model do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
  end

  describe "#destroy_with_status!" do
    it "destroys the booking and its old status row" do
      booking = create(:sub_space_booking, :with_old_status_row)
      status_id = booking.sub_space_booking_status_id

      booking.destroy_with_status!

      expect(described_class.exists?(booking.id)).to be(false)
      expect(SubSpaceBookingStatus.exists?(status_id)).to be(false)
    end

    it "destroys a booking that has no old status row" do
      booking = create(:sub_space_booking)
      expect(booking.reload.sub_space_booking_status_id).to be_nil

      expect { described_class.find(booking.id).destroy_with_status! }
        .to change(described_class, :count).by(-1)
    end

    it "leaves the booking and its status linked when the destroy fails" do
      booking = create(:sub_space_booking, :with_old_status_row)
      status_id = booking.sub_space_booking_status_id
      allow_any_instance_of(described_class).to receive(:destroy!).and_raise(ActiveRecord::RecordNotDestroyed)

      expect { described_class.find(booking.id).destroy_with_status! }.to raise_error(ActiveRecord::RecordNotDestroyed)

      expect(booking.reload.sub_space_booking_status_id).to eq(status_id)
      expect(SubSpaceBookingStatus.find(status_id).sub_space_booking_id).to eq(booking.id)
    end
  end

  describe "status" do
    let(:booking) { create(:sub_space_booking) }

    def legacy_status(record)
      SubSpaceBookingStatus.find_by(sub_space_booking_id: record.id)&.booking_status
    end

    it "is pending, approved or declined, and the scopes follow it" do
      booking.change_status!(@approved_status)
      expect(booking.reload).to be_approved
      expect(booking).not_to be_pending
      expect(described_class.approved).to contain_exactly(booking)
      expect(described_class.pending).to be_empty
      booking.change_status!(@declined_status)
      expect(booking.reload).to be_declined
      expect(described_class.declined).to contain_exactly(booking)
    end

    it "is required for a new booking, and must exist" do
      new_booking = build(:sub_space_booking, booking_status: nil)
      expect(new_booking).not_to be_valid
      expect(new_booking.errors[:booking_status]).to be_present
      new_booking.booking_status_id = -1
      expect(new_booking).not_to be_valid
    end

    it "can be left out when only the other checks are wanted" do
      new_booking = build(:sub_space_booking, booking_status: nil)
      expect(new_booking.valid_without_status?).to be(true)
      new_booking.name = nil
      expect(new_booking.valid_without_status?).to be(false)
    end

    it "is not needed to save changes to a booking that has none" do
      booking.update_column(:booking_status_id, nil)
      expect(described_class.find(booking.id).update(name: "Renamed")).to be(true)
    end

    it "refuses a plain save of a new booking without a status" do
      expect { build(:sub_space_booking, booking_status: nil).save! }.to raise_error(ActiveRecord::RecordInvalid)
    end

    describe "#save_with_status!" do
      it "saves the booking with the status and writes no old status row" do
        new_booking = build(:sub_space_booking, booking_status: nil)

        new_booking.save_with_status!(@approved_status)

        expect(new_booking.reload.booking_status).to eq(@approved_status)
        expect(new_booking.sub_space_booking_status_id).to be_nil
        expect(SubSpaceBookingStatus.where(sub_space_booking_id: new_booking.id)).to be_empty
      end

      it "saves nothing when the booking is invalid" do
        new_booking = build(:sub_space_booking, booking_status: nil, name: nil)

        expect { new_booking.save_with_status!(@approved_status) }.to raise_error(ActiveRecord::RecordInvalid)

        expect(described_class.count).to eq(0)
        expect(SubSpaceBookingStatus.count).to eq(0)
      end
    end

    describe "#change_status!" do
      it "sets the status and writes no old status row" do
        booking.change_status!(@approved_status)

        expect(booking.reload.booking_status).to eq(@approved_status)
        expect(SubSpaceBookingStatus.where(sub_space_booking_id: booking.id)).to be_empty
      end

      it "leaves an existing old status row as it was" do
        old = create(:sub_space_booking, :with_old_status_row)

        described_class.find(old.id).change_status!(@declined_status)

        expect(old.reload.booking_status).to eq(@declined_status)
        expect(legacy_status(old)).to eq(@pending_status)
      end

      it "works on a booking that no longer passes validation" do
        booking.update_columns(end_time: booking.start_time - 1.hour)

        described_class.find(booking.id).change_status!(@approved_status)

        expect(booking.reload).to be_approved
      end
      it "moves updated_at" do
        booking
        travel_to(BookingClock::NOW + 1.hour)

        booking.change_status!(@approved_status)

        expect(booking.reload.updated_at).to eq(BookingClock::NOW + 1.hour)
      end
    end

    describe "status and status id written together" do
      def columns(record)
        described_class.where(id: record.id).pick(:status, :booking_status_id)
      end

      it "keeps both on save_with_status!, change_status!, change_status_of!, approve and decline" do
        new_booking = build(:sub_space_booking, booking_status: nil)
        expect(new_booking.status).to be_nil
        new_booking.save_with_status!(@approved_status)
        expect(columns(new_booking)).to eq(["approved", @approved_status.id])

        booking.change_status!(@declined_status)
        expect(columns(booking)).to eq(["declined", @declined_status.id])
        described_class.change_status_of!([booking], @pending_status)
        expect(columns(booking)).to eq(["pending", @pending_status.id])

        expect(described_class.find(booking.id).approve_if_pending!(by: create(:user, :admin))).to be(true)
        expect(columns(booking)).to eq(["approved", @approved_status.id])
        booking.change_status!(@pending_status)
        expect(described_class.find(booking.id).decline_if_pending!).to be(true)
        expect(columns(booking)).to eq(["declined", @declined_status.id])
      end

      it "sets the status when the status row is assigned, and clears both with nil" do
        made = described_class.new(booking_status: @declined_status)
        expect(made.status).to eq("declined")
        made.booking_status = nil
        expect([made.status, made.booking_status_id]).to eq([nil, nil])
      end

      it "reads the state from status alone" do
        booking.update_columns(status: "approved", booking_status_id: nil)
        expect(described_class.find(booking.id)).to be_approved
        expect(described_class.approved).to contain_exactly(booking)
        expect(described_class.pending).to be_empty
      end

      it "refuses a new booking whose status row stands for no status" do
        ghost = BookingStatus.create!(name: "Ghost")
        new_booking = build(:sub_space_booking, booking_status: nil)

        expect { new_booking.save_with_status!(ghost) }.to raise_error(ActiveRecord::RecordInvalid, /Status/)
        expect(described_class.count).to eq(0)
      end

      it "refuses a status outside the three" do
        new_booking = build(:sub_space_booking)
        new_booking.status = "cancelled"
        expect(new_booking).not_to be_valid
        expect(new_booking.errors[:status]).to be_present
        expect { booking.update_column(:status, "cancelled") }.to raise_error(ActiveRecord::StatementInvalid)
      end
    end

    describe "while status and status id disagree (older code wrote only the id)" do
      let(:admin) { create(:user, :admin) }

      def stale(status:, id_status:)
        booking.update_columns(status: status, booking_status_id: id_status&.id)
        described_class.find(booking.id)
      end

      # status column, status row (nil: no row) => the status every page and decision reads
      let(:rule) do
        {
        %w[pending pending] => "pending", %w[approved approved] => "approved", %w[declined declined] => "declined",
        ["pending", nil] => "pending", ["approved", nil] => "approved", ["declined", nil] => "declined",
        %w[pending approved] => "approved", %w[pending declined] => "declined",
        %w[approved pending] => "approved", %w[declined pending] => "declined",
        %w[approved declined] => "declined", %w[declined approved] => "approved"
        }
      end

      it "lets a decision win over pending, reads the row in an approved-declined conflict, in Ruby and in SQL" do
        rows = { "pending" => @pending_status, "approved" => @approved_status, "declined" => @declined_status }
        rule.each do |(status, row), expected|
          record = stale(status: status, id_status: rows[row])
          scopes = %w[pending approved declined].select { |name| described_class.public_send(name).exists?(booking.id) }

          expect([record.current_status, scopes]).to eq([expected, [expected]]), "#{status} / #{row.inspect}"
        end
      end

      it "does not approve or decline a booking the status row says is no longer pending" do
        expect(stale(status: "pending", id_status: @approved_status).approve_if_pending!(by: admin)).to be(false)
        record = described_class.find(booking.id)
        expect(record.decline_if_pending!).to be(false)
        expect(record.status).to eq("pending")
        expect(described_class.where(id: booking.id).pick(:status, :booking_status_id)).to eq(["pending", @approved_status.id])
      end

      it "does not move a booking whose status holds a decision back by its pending row" do
        record = stale(status: "declined", id_status: @pending_status)

        expect(record.approve_if_pending!(by: admin)).to be(false)
        expect(described_class.where(id: booking.id).pick(:status, :booking_status_id)).to eq(["declined", @pending_status.id])
      end

      it "reads status when the status row stands for no status" do
        ghost = BookingStatus.create!(name: "Ghost")
        booking.update_columns(status: "declined", booking_status_id: ghost.id)

        expect(described_class.find(booking.id)).to be_declined
        expect(described_class.declined).to contain_exactly(booking)
      end
    end

    it "leaves the recorded status reconciliations as they are when a status changes" do
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        INSERT INTO booking_status_reconciliations (sub_space_booking_id, was_booking_status_id, now_booking_status_id, created_at)
        VALUES (#{booking.id}, #{@pending_status.id}, #{@approved_status.id}, now())
      SQL
      recorded = -> { ActiveRecord::Base.connection.select_rows("SELECT * FROM booking_status_reconciliations") }
      before = recorded.call

      booking.change_status!(@approved_status)
      described_class.find(booking.id).change_status!(@pending_status)
      described_class.find(booking.id).decline_if_pending!

      expect(recorded.call).to eq(before)
    end

    describe ".change_status_of!" do
      it "changes the listed bookings and no others, and writes no old status rows" do
        listed = create_list(:sub_space_booking, 2)
        other = create(:sub_space_booking)

        described_class.change_status_of!(listed, @declined_status)

        expect(listed.map { |b| b.reload.booking_status }).to all(eq(@declined_status))
        expect(other.reload.booking_status).to eq(@pending_status)
        expect(SubSpaceBookingStatus.count).to eq(0)
      end
      it "changes none of them when one cannot be changed" do
        saved = create(:sub_space_booking)

        expect { described_class.change_status_of!([saved, build(:sub_space_booking)], @approved_status) }
          .to raise_error(ActiveRecord::ActiveRecordError)

        expect(described_class.find(saved.id).booking_status).to eq(@pending_status)
      end
    end

    describe "#approve_if_pending! and #decline_if_pending!" do
      it "approve returns false the second time and changes nothing" do
        booking = create(:sub_space_booking)
        expect(booking.approve_if_pending!(by: booking.user)).to be(true)
        before = described_class.find(booking.id).attributes

        expect(described_class.find(booking.id).approve_if_pending!(by: create(:user, :admin))).to be(false)

        expect(described_class.find(booking.id).attributes).to eq(before)
      end

      it "approve stamps who approved it and when" do
        booking = create(:sub_space_booking)
        admin = create(:user, :admin)

        booking.approve_if_pending!(by: admin)

        expect(booking.reload).to have_attributes(approved_by_id: admin.id, approved_at: BookingClock::NOW)
      end

      it "decline clears an earlier approval stamp" do
        admin = create(:user, :admin)
        booking = create(:sub_space_booking, approved_by_id: admin.id, approved_at: BookingClock::NOW)

        booking.decline_if_pending!

        expect(booking.reload).to have_attributes(approved_by_id: nil, approved_at: nil)
        expect(booking).to be_declined
      end

      it "decline returns false the second time and changes nothing" do
        booking = create(:sub_space_booking)
        expect(booking.decline_if_pending!).to be(true)
        before = described_class.find(booking.id).attributes

        expect(described_class.find(booking.id).decline_if_pending!).to be(false)

        expect(described_class.find(booking.id).attributes).to eq(before)
      end

      it "change the status and write no old status row" do
        approved, declined = create_list(:sub_space_booking, 2)

        expect(approved.approve_if_pending!(by: approved.user)).to be(true)
        expect(declined.decline_if_pending!).to be(true)

        expect(approved.reload).to be_approved
        expect(declined.reload).to be_declined
        expect(SubSpaceBookingStatus.count).to eq(0)
      end
    end
  end

  describe "validations" do
    it "needs name, description, start_time, end_time (i18n full messages)" do
      blank = described_class.new(sub_space: nil, booking_status: @pending_status)
      expect(blank.valid?).to be(false)
      expect(blank.errors.full_messages).to eq(
        [
          "Sub space must exist",
          "Name This field is required.",
          "Description This field is required.",
          "Start time This field is required.",
          "End time This field is required."
        ]
      )
    end

    it "rejects start >= end with an error on the end time" do
      b = described_class.new(
        sub_space: create(:sub_space), booking_status: @pending_status,
        name: "N", description: "D",
        start_time: DateTime.parse("2027-03-03 10:00"),
        end_time: DateTime.parse("2027-03-03 10:00")
      )
      expect(b).not_to be_valid
      expect(b.errors.full_messages).to eq(["End time must be after the start time."])
      expect(b.errors.where(:end_time, :before_start)).to be_present
      I18n.with_locale(:fr) do
        b.valid?
        expect(b.errors.full_messages.first).to include("doit être après l'heure de début.")
      end
    end

    # no overlap validation
    it "allows two overlapping bookings (no overlap validation)" do
      subspace = create(:sub_space)
      existing = create(:sub_space_booking, sub_space: subspace,
             start_time: DateTime.parse("2027-03-03 10:00"),
             end_time: DateTime.parse("2027-03-03 12:00"))
      overlapping = described_class.new(
        sub_space: subspace, user: existing.user, booking_status: @pending_status,
        name: "Over", description: "D",
        start_time: DateTime.parse("2027-03-03 11:00"),
        end_time: DateTime.parse("2027-03-03 12:00")
      )
      expect(overlapping).to be_valid
      expect(overlapping.save!).to be_truthy
      expect(described_class.where(sub_space: subspace).order(:id).pluck(:name))
        .to eq([existing.name, "Over"])
    end

    describe "past-date rule",
      mutant_expression: ["SubSpaceBooking.start_in_past?", "SubSpaceBooking"] do
      let(:room) { create(:sub_space) }

      def fresh(start_time, end_time = start_time + 1.hour)
        described_class.new(sub_space: room, booking_status: @pending_status, name: "N", description: "D",
                            start_time: start_time, end_time: end_time)
      end

      it "rejects a new booking that starts in the past, with the i18n message" do
        b = fresh(2.years.ago)
        expect(b).not_to be_valid
        expect(b.errors.full_messages)
          .to eq(["Start time cannot be in the past. Pick a start time from now on."])
        expect(b.errors.of_kind?(:start_time, :in_the_past)).to be(true)
      end

      it "rejects a start one minute ago, even when the booking is still running" do
        expect(fresh(1.minute.ago, 1.hour.from_now)).not_to be_valid
      end

      it "accepts a start in the current minute and any later one" do
        expect(fresh(Time.current.beginning_of_minute)).to be_valid
        expect(fresh(1.minute.from_now)).to be_valid
      end

      it "has a French message" do
        b = fresh(1.day.ago)
        b.valid?
        expect(I18n.with_locale(:fr) { b.errors.full_messages }).to eq(
          ["Heure de début ne peut pas être dans le passé. Choisissez une heure de début à partir de maintenant."]
        )
      end

      it "lets an existing past booking save when its times stay put" do
        old = create(:sub_space_booking, sub_space: room, start_time: 3.days.ago, end_time: 3.days.ago + 1.hour)
        old = described_class.find(old.id)
        old.name = "Renamed"
        old.public = true
        old.start_time = old.start_time # an unchanged value is not a change
        expect(old.save).to be(true)
        expect(old.reload.name).to eq("Renamed")
      end

      it "refuses to move an existing booking so that it starts in the past" do
        future = described_class.find(create(:sub_space_booking, sub_space: room,
                                                                 start_time: 1.day.from_now,
                                                                 end_time: 1.day.from_now + 1.hour).id)
        expect(future.update(start_time: 1.day.ago)).to be(false)
        expect(future.errors.of_kind?(:start_time, :in_the_past)).to be(true)
      end

      # a booking in progress may move
      # its END, if the start stays put and the new end is after now.
      describe "a booking already in progress" do
        def in_progress
          described_class.find(create(:sub_space_booking, sub_space: room,
                                                          start_time: 1.hour.ago,
                                                          end_time: 1.hour.from_now).id)
        end

        it "may be extended" do
          booking = in_progress
          expect(booking.update(end_time: 2.hours.from_now)).to be(true)
        end

        it "may be shortened to an end after now" do
          booking = in_progress
          expect(booking.update(end_time: 1.minute.from_now)).to be(true)
        end

        it "may not end in the past (or right now): the error is on end_time, en and fr" do
          booking = in_progress
          expect(booking.update(end_time: Time.current)).to be(false)
          expect(booking.update(end_time: 10.minutes.ago)).to be(false)
          expect(booking.errors.of_kind?(:end_time, :in_the_past)).to be(true)
          expect(booking.errors.full_messages).to eq(
            ["End time cannot be in the past for a booking that has already started. Pick an end time after now."]
          )
          expect(I18n.with_locale(:fr) { booking.errors.full_messages }).to eq(
            ["Heure de fin ne peut pas être dans le passé pour une réservation déjà commencée. " \
             "Choisissez une heure de fin après maintenant."]
          )
        end

        it "may not move its start, even with the end in the future" do
          booking = in_progress
          expect(booking.update(start_time: 30.minutes.ago, end_time: 2.hours.from_now)).to be(false)
          expect(booking.errors.of_kind?(:start_time, :in_the_past)).to be(true)
        end

        it "a booking that has not started may move only its end" do
          booking = described_class.find(create(:sub_space_booking, sub_space: room,
                                                                    start_time: 1.hour.from_now,
                                                                    end_time: 2.hours.from_now).id)
          expect(booking.update(end_time: 3.hours.from_now)).to be(true)
        end

        it "a booking that already ended may not have its times changed at all" do
          ended = described_class.find(create(:sub_space_booking, sub_space: room,
                                                                  start_time: 3.hours.ago,
                                                                  end_time: 1.hour.ago).id)
          expect(ended.update(end_time: 2.hours.ago)).to be(false)
          expect(ended.errors.of_kind?(:end_time, :booking_ended)).to be(true)
        end
      end

      it "compares the times at minute precision: resubmitting 09:00 for a stored 09:00:30 is not a move" do
        stored = Time.zone.parse("2026-11-30 09:00:30") # past at BookingClock::NOW
        row = create(:sub_space_booking, sub_space: room, start_time: stored, end_time: stored + 1.hour)
        row = described_class.find(row.id)
        expect(row.start_time.sec).to eq(30)
        row.assign_attributes(name: "Renamed", start_time: "2026-11-30 09:00", end_time: "2026-11-30 10:00")
        expect(row.save).to be(true)
        expect(row.reload.name).to eq("Renamed")
      end

      it "judges against reference_time when it is set (one clock read per request)" do
        b = fresh(10.minutes.ago)
        b.reference_time = 1.hour.ago
        expect(b).to be_valid
        b.reference_time = Time.current
        expect(b).not_to be_valid
      end

      it "past_start_message is the full start-time error, built without a record (en and fr)" do
        expect(described_class).not_to receive(:new)
        expect(described_class.past_start_message)
          .to eq("Start time cannot be in the past. Pick a start time from now on.")
        expect(I18n.with_locale(:fr) { described_class.past_start_message })
          .to eq("Heure de début ne peut pas être dans le passé. Choisissez une heure de début à partir de maintenant.")
      end

      # The start and the end are both judged against the current minute.
      it "rounds now to the minute for the end check too" do
        booking = described_class.find(create(:sub_space_booking, sub_space: room,
                                                                  start_time: 1.hour.ago,
                                                                  end_time: 1.hour.from_now).id)
        travel_to(BookingClock::NOW + 30.seconds)
        expect(booking.update(end_time: BookingClock::NOW + 20.seconds)).to be(true) # this minute
        expect(booking.update(end_time: BookingClock::NOW - 1.second)).to be(false)  # the minute before
        expect(booking.errors.of_kind?(:end_time, :in_the_past)).to be(true)
      end

      it "times_changing? compares at minute precision" do
        stored = Time.zone.parse("2026-12-03 09:00:30")
        row = described_class.find(create(:sub_space_booking, sub_space: room,
                                                              start_time: stored, end_time: stored + 1.hour).id)
        row.start_time = "2026-12-03 09:00"
        expect(row.times_changing?).to be(false)
        row.start_time = "2026-12-03 09:01"
        expect(row.times_changing?).to be(true)
      end

      # The factory's bypass covers only its own INSERT.
      it "checks a factory-built record like any other" do
        expect(build(:sub_space_booking, sub_space: room, start_time: 1.day.ago, end_time: 1.day.ago + 1.hour))
          .not_to be_valid
        created = create(:sub_space_booking, sub_space: room, start_time: 1.day.ago, end_time: 1.day.ago + 1.hour)
        expect(created.allow_past_start).to be_nil
        expect(created.update(start_time: 2.days.ago)).to be(false)
      end

      it "lets the Google Calendar mirror (allow_past_start) save a past event" do
        b = fresh(1.week.ago)
        b.allow_past_start = true
        expect(b).to be_valid
      end
    end

    # The status row refuses its own destroy while the booking points at it, so a plain destroy is
    # refused and nothing is deleted; destroy_with_status! is the way to remove a booking.
    it "destroy is refused and both rows survive" do
      booking = create(:sub_space_booking, :with_old_status_row, name: "N", description: "D",
                       start_time: DateTime.parse("2027-03-03 10:00"),
                       end_time: DateTime.parse("2027-03-03 11:00"))
      status_row = described_class
                   .find(booking.id).sub_space_booking_status

      expect(booking.destroy).to be(false)
      expect(described_class.exists?(booking.id)).to be(true)
      expect(SubSpaceBookingStatus.exists?(status_row.id)).to be(true)
    end

    it "allows a nil user + nil recurring booking (optional belongs_to)" do
      b = described_class.new(
        sub_space: create(:sub_space),
        name: "Lonely", description: "D",
        start_time: DateTime.parse("2027-03-03 10:00"),
        end_time: DateTime.parse("2027-03-03 11:00")
      )
      expect(b.user).to be_nil
      expect(b.recurring_booking).to be_nil
      expect(b.valid_without_status?).to be(true)
    end
  end

  describe "room checks" do
    let(:room) { create(:sub_space) }
    let(:owner) { create(:user, :regular_user) }

    def booking_at(day, from, to, **attrs)
      described_class.new({ sub_space: room, user: owner, name: "B", description: "D",
                            start_time: Time.zone.parse("#{day} #{from}"),
                            end_time: Time.zone.parse("#{day} #{to}") }.merge(attrs))
    end

    def saved_at(day, from, to, **attrs)
      create(:sub_space_booking, { sub_space: room, user: owner,
                                   start_time: Time.zone.parse("#{day} #{from}"),
                                   end_time: Time.zone.parse("#{day} #{to}") }.merge(attrs))
    end

    describe "#overlaps_block?" do
      it "is true only for a block of the same room that overlaps the times, not counting the booking itself" do
        saved_at("2027-04-03", "12:00", "14:00", blocking: true)
        saved_at("2027-04-03", "08:00", "09:00", blocking: false)
        create(:sub_space_booking, sub_space: create(:sub_space), blocking: true,
                                   start_time: Time.zone.parse("2027-04-03 08:00"),
                                   end_time: Time.zone.parse("2027-04-03 09:00"))

        expect(booking_at("2027-04-03", "13:00", "15:00").overlaps_block?).to be(true)
        expect(booking_at("2027-04-03", "14:00", "15:00").overlaps_block?).to be(false)
        expect(booking_at("2027-04-03", "08:30", "09:30").overlaps_block?).to be(false)
        block = described_class.find_by!(blocking: true, sub_space: room)
        expect(block.overlaps_block?).to be(false)
      end

      it "is false while a time is missing" do
        saved_at("2027-04-03", "12:00", "14:00", blocking: true)
        expect(booking_at("2027-04-03", "13:00", "15:00", end_time: nil).overlaps_block?).to be(false)
        expect(booking_at("2027-04-03", "13:00", "15:00", start_time: nil).overlaps_block?).to be(false)
      end
      it "is true for a block that starts while the booking is running" do
        saved_at("2027-04-03", "12:00", "14:00", blocking: true)

        expect(booking_at("2027-04-03", "11:00", "13:00").overlaps_block?).to be(true)
      end
    end

    describe "#moving?" do
      it "is true when the times or the room change, and false for a rename" do
        booking = saved_at("2027-04-03", "10:00", "11:00")
        booking.name = "Renamed"
        expect(booking.moving?).to be(false)
        booking.sub_space = create(:sub_space)
        expect(booking.moving?).to be(true)
        booking.reload.end_time += 1.hour
        expect(booking.moving?).to be(true)
      end
    end

    describe "#owner_hours_that_week" do
      it "sums the owner's other hours in the room in the booking's week" do
        saved_at("2027-04-05", "10:00", "12:00") # Monday, same week
        saved_at("2027-04-11", "10:00", "11:00") # Sunday, same week
        saved_at("2027-04-12", "10:00", "13:00") # next Monday
        create(:sub_space_booking, sub_space: room, start_time: Time.zone.parse("2027-04-06 10:00"),
                                   end_time: Time.zone.parse("2027-04-06 15:00")) # someone else
        own = saved_at("2027-04-07", "10:00", "14:00")

        expect(own.owner_hours_that_week).to eq(3)
        expect(booking_at("2027-04-07", "10:00", "11:00").owner_hours_that_week).to eq(7)
      end
      it "does not count the owner's hours in another room" do
        saved_at("2027-04-07", "10:00", "12:00")

        expect(booking_at("2027-04-07", "10:00", "11:00", sub_space: create(:sub_space)).owner_hours_that_week).to eq(0)
      end
    end

    describe "#duration_hours" do
      it "is the length in hours, and nil while a time is missing" do
        expect(booking_at("2027-04-07", "10:00", "11:30").duration_hours).to eq(1.5)
        expect(booking_at("2027-04-07", "10:00", "11:30", end_time: nil).duration_hours).to be_nil
        expect(booking_at("2027-04-07", "10:00", "11:30", start_time: nil).duration_hours).to be_nil
      end
    end

    describe "#exceeds_maximum_duration?" do
      it "is false for a room without a maximum duration" do
        expect(booking_at("2027-04-07", "10:00", "20:00").exceeds_maximum_duration?).to be(false)
      end

      it "is true only beyond the room's maximum duration" do
        room.update!(maximum_booking_duration: 2)
        expect(booking_at("2027-04-07", "10:00", "12:01").exceeds_maximum_duration?).to be(true)
        expect(booking_at("2027-04-07", "10:00", "12:00").exceeds_maximum_duration?).to be(false)
      end

      it "is false while a time is missing" do
        room.update!(maximum_booking_duration: 2)
        expect(booking_at("2027-04-07", "10:00", "13:00", end_time: nil).exceeds_maximum_duration?).to be(false)
        expect(booking_at("2027-04-07", "10:00", "13:00", start_time: nil).exceeds_maximum_duration?).to be(false)
      end
    end

    describe "#exceeds_weekly_hours?" do
      it "is false for a room without a weekly maximum" do
        saved_at("2027-04-06", "10:00", "20:00")
        expect(booking_at("2027-04-07", "10:00", "20:00").exceeds_weekly_hours?).to be(false)
      end

      it "is true only when the owner's other hours that week plus this booking pass the room's weekly maximum" do
        room.update!(maximum_booking_hours_per_week: 3)
        saved_at("2027-04-06", "10:00", "12:00")

        expect(booking_at("2027-04-07", "10:00", "11:01").exceeds_weekly_hours?).to be(true)
        expect(booking_at("2027-04-07", "10:00", "11:00").exceeds_weekly_hours?).to be(false)
        expect(booking_at("2027-04-14", "10:00", "13:00").exceeds_weekly_hours?).to be(false) # next week
      end

      it "is false while a time is missing" do
        room.update!(maximum_booking_hours_per_week: 1)
        expect(booking_at("2027-04-07", "10:00", "13:00", start_time: nil).exceeds_weekly_hours?).to be(false)
        expect(booking_at("2027-04-07", "10:00", "13:00", end_time: nil).exceeds_weekly_hours?).to be(false)
      end
    end

    describe "#apply_initial_state" do
      let(:admin) { create(:user, :admin) }

      it "approves an admin's booking, stamps the approval and takes the room's default visibility" do
        room.update!(approval_required: true, default_public: true)
        booking = booking_at("2027-04-07", "10:00", "13:00")

        booking.apply_initial_state(by: admin)

        expect(booking.booking_status_id).to eq(@approved_status.id)
        expect(booking.public).to be(true)
        expect(booking.approved_by_id).to eq(admin.id)
        expect(booking.approved_at).to eq(Time.current)
        expect(booking).to be_new_record
      end

      it "gives a user's booking the room's initial status and visibility, with no approval stamp" do
        room.update!(approval_required: true, default_public: false)
        booking = booking_at("2027-04-07", "10:00", "13:00")

        booking.apply_initial_state(by: owner)

        expect(booking.booking_status_id).to eq(@pending_status.id)
        expect(booking.public).to be(false)
        expect(booking.approved_by_id).to be_nil
        expect(booking.approved_at).to be_nil
      end

      it "leaves a user's automatically approved booking without an approval stamp" do
        booking = booking_at("2027-04-07", "10:00", "11:00")

        booking.apply_initial_state(by: owner)

        expect(booking.booking_status_id).to eq(@approved_status.id)
        expect(booking.approved_by_id).to be_nil
        expect(booking.approved_at).to be_nil
      end
    end

    describe "#initial_status" do
      it "is approved for an admin and in a room that needs no approval" do
        room.update!(approval_required: true)
        expect(booking_at("2027-04-07", "10:00", "11:00").initial_status(booked_by_admin: true)).to eq(@approved_status)
        room.update!(approval_required: false)
        expect(booking_at("2027-04-07", "10:00", "11:00").initial_status(booked_by_admin: false)).to eq(@approved_status)
      end

      it "is approved up to the room's automatic-approval hours and pending beyond them or without them" do
        room.update!(approval_required: true, max_automatic_approval_hour: 2)
        expect(booking_at("2027-04-07", "10:00", "12:00").initial_status(booked_by_admin: false)).to eq(@approved_status)
        expect(booking_at("2027-04-07", "10:00", "12:01").initial_status(booked_by_admin: false)).to eq(@pending_status)
        room.update!(max_automatic_approval_hour: nil)
        expect(booking_at("2027-04-07", "10:00", "10:30").initial_status(booked_by_admin: false)).to eq(@pending_status)
      end

      it "is pending while a time is missing, even in a room with automatic-approval hours" do
        room.update!(approval_required: true, max_automatic_approval_hour: 2)
        expect(booking_at("2027-04-07", "10:00", "11:00", end_time: nil).initial_status(booked_by_admin: false)).to eq(@pending_status)
        expect(booking_at("2027-04-07", "10:00", "11:00", start_time: nil).initial_status(booked_by_admin: false)).to eq(@pending_status)
      end
      it "is approved below the automatic-approval hours" do
        room.update!(approval_required: true, max_automatic_approval_hour: 2)
        booking = booking_at("2027-04-07", "10:00", "11:00")

        expect(booking.initial_status(booked_by_admin: false)).to eq(@approved_status)
      end
    end
  end

  describe "COLOR_LEGEND constant" do
    it "pins the exact 5-entry legend in order" do
      expect(described_class.color_legend).to eq(
        [
          { id: "your_pending_bookings", color: "#B5A500" },
          { id: "your_confirmed_bookings", color: "#49794b" },
          { id: "other_pending_bookings", color: "#FFA500" },
          { id: "other_confirmed_bookings", color: "#497979" },
          { id: "blocking_booking", color: "#ABABABFF" }
        ]
      )
    end
  end

  describe "#color" do
    let(:user) { create(:user, :regular_user, booking_approval: true) }
    let(:subspace) { create(:sub_space) }

    def booking(status_row = @approved_status, **attrs)
      made = create(:sub_space_booking, { sub_space: subspace, user: user,
                   start_time: DateTime.parse("2027-04-05 10:00"),
                   end_time: DateTime.parse("2027-04-05 11:00") }.merge(attrs))
      made.change_status!(status_row)
      made
    end

    it "maps the 4 status colors, blocking first" do
      expect(booking(@pending_status).color(user.id)).to eq("#B5A500")
      expect(booking(@approved_status).color(user.id)).to eq("#49794b")
      expect(booking(@pending_status, user: create(:user)).color(user.id))
        .to eq("#FFA500")
      expect(booking(@approved_status, user: create(:user)).color(user.id))
        .to eq("#497979")
      expect(booking(@approved_status, blocking: true, user: create(:user))
               .color(user.id)).to eq("#ABABABFF")
    end

    it "blocking colors win over status even when owner views it" do
      expect(booking(@approved_status, blocking: true).color(user.id))
        .to eq("#ABABABFF")
    end
  end

  describe "#details_visible_to?" do
    let(:owner) { create(:user, :regular_user) }
    let(:other) { create(:user, :regular_user) }
    let(:staff) { create(:user, :staff) }
    let(:admin) { create(:user, :admin) }

    def booking(**attrs)
      build(:sub_space_booking, { user: owner, public: false, blocking: false }.merge(attrs))
    end

    it "shows a public booking, blocking or not, to everyone" do
      [booking(public: true), booking(public: true, blocking: true)].each do |made|
        expect([other, staff, admin, User.new].map { |viewer| made.details_visible_to?(viewer) }).to all(be(true))
      end
    end

    it "shows a private booking to its owner and admins only" do
      made = booking
      expect(made.details_visible_to?(owner)).to be(true)
      expect(made.details_visible_to?(admin)).to be(true)
      expect(made.details_visible_to?(other)).to be(false)
      expect(made.details_visible_to?(staff)).to be(false)
    end

    it "shows a private blocking booking to admins only, its non-admin owner included" do
      made = booking(blocking: true)
      expect(made.details_visible_to?(admin)).to be(true)
      expect(made.details_visible_to?(owner)).to be(false)
      expect(made.details_visible_to?(staff)).to be(false)
      expect(made.details_visible_to?(other)).to be(false)
    end

    it "does not treat a guest as the owner of a booking without an owner" do
      expect(booking(user: nil).details_visible_to?(User.new)).to be(false)
      expect(booking(user: nil).details_visible_to?(admin)).to be(true)
    end
  end

  describe "Google calendar used for bookings" do
    let(:shared_calendar) { "c_hbktsseobsqd92u5rufsjbcok8@group.calendar.google.com" }
    let(:service) { instance_double(Google::Apis::CalendarV3::CalendarService, "authorization=": nil) }

    before do
      allow(Google::Apis::CalendarV3::CalendarService).to receive(:new).and_return(service)
      allow(described_class).to receive(:authorizer).and_return(double("auth"))
    end

    ["STM 124", "STM 126", "Another room"].each do |name|
      it "inserts and deletes bookings of #{name} on the shared booking calendar" do
        booking = create(:sub_space_booking, sub_space: create(:sub_space, name: name))
        expect(service).to receive(:insert_event)
          .with(shared_calendar, anything).and_return(double(id: "g1"))
        described_class.upsert_booking(booking)
        expect(booking.reload.google_booking_id).to eq("g1")

        expect(service).to receive(:delete_event).with(shared_calendar, "g1")
        described_class.delete_booking(booking)
      end
    end

    describe "when Google fails" do
      let(:booking) { create(:sub_space_booking) }

      def reported(klass, source)
        expect(Rails.error).to receive(:report)
          .with(instance_of(klass), hash_including(handled: true, context: hash_including(source: source, sub_space_booking_id: booking.id)))
      end

      it "reports a failed create and leaves the booking without a Google id" do
        allow(service).to receive(:insert_event).and_raise(Faraday::ConnectionFailed, "down")
        reported(Faraday::ConnectionFailed, "sub_space_booking.upsert_booking")
        described_class.upsert_booking(booking)
        expect(booking.reload.google_booking_id).to be_nil
      end

      it "reports a failed update" do
        booking.update!(google_booking_id: "g1")
        allow(service).to receive(:update_event).and_raise(Google::Apis::ClientError.new("bad"))
        reported(Google::Apis::ClientError, "sub_space_booking.upsert_booking")
        described_class.upsert_booking(booking)
      end

      it "reports a failed delete" do
        booking.update!(google_booking_id: "g1")
        allow(service).to receive(:delete_event).and_raise(Google::Apis::ClientError.new("forbidden", status_code: 403))
        reported(Google::Apis::ClientError, "sub_space_booking.delete_booking")
        described_class.delete_booking(booking)
      end

      it "does not report a delete of an event Google no longer has" do
        booking.update!(google_booking_id: "g1")
        allow(service).to receive(:delete_event).and_raise(Google::Apis::ClientError.new("gone", status_code: 404))
        expect(Rails.error).not_to receive(:report)
        described_class.delete_booking(booking)
      end
    end

    it "is the calendar the event publisher falls back to for spaces it does not list" do
      expect(GoogleCalendar::EventPublisher.calendar_id_for(create(:space, name: "Elsewhere")))
        .to eq(shared_calendar)
    end
  end

  describe "#approvable_by?" do
    let(:owner) { create(:user, :regular_user) }
    let(:record) { create(:sub_space_booking, user: owner) }

    it "is refused for the person it belongs to" do
      expect(record.approvable_by?(owner)).to be(false)
    end

    it "is refused for an admin on their own booking" do
      admin = create(:user, :admin)
      expect(create(:sub_space_booking, user: admin).approvable_by?(admin)).to be(false)
    end

    it "is allowed for other staff" do
      expect(record.approvable_by?(create(:user, :staff))).to be(true)
    end

    it "is allowed for another admin" do
      expect(record.approvable_by?(create(:user, :admin))).to be(true)
    end

    it "is refused for a guest" do
      expect(record.approvable_by?(User.new)).to be(false)
    end
  end

  describe "#save_booked_by" do
    let(:owner) { create(:user, :regular_user) }
    let(:room) { create(:sub_space, approval_required: true) }

    def made(**attrs)
      described_class.new({ sub_space: room, user: owner, name: "B", description: "D",
                            start_time: Time.zone.parse("2027-04-07 10:00"),
                            end_time: Time.zone.parse("2027-04-07 11:00") }.merge(attrs))
    end

    it "saves the booking with its first status and returns nil" do
      booking = made

      expect(booking.save_booked_by(owner)).to be_nil

      expect(booking).to be_persisted
      expect(booking.reload.booking_status).to eq(@pending_status)
      expect(booking.recurring_booking).to be_nil
    end

    it "puts the booking in the series it is given" do
      series = RecurringBooking.create!
      booking = made

      booking.save_booked_by(owner, recurring_booking: series)

      expect(booking.reload.recurring_booking).to eq(series)
    end

    it "returns the refusal of the record's own checks and saves nothing" do
      booking = made(name: nil)

      refusal = booking.save_booked_by(owner)

      expect(refusal.errors).to include(a_string_starting_with("Name"))
      expect(described_class.count).to eq(0)
    end
  end

  describe "when the status changes" do
    let!(:booking) { create(:sub_space_booking) }
    let(:later) { BookingClock::NOW + 1.hour }

    before { travel_to(later) }

    it "moves updated_at on an approval" do
      booking.approve_if_pending!(by: create(:user, :admin))

      expect(booking.reload.updated_at).to eq(later)
    end

    it "keeps this record's other unsaved changes when a claim is lost" do
      stale = described_class.find(booking.id)
      described_class.find(booking.id).decline_if_pending!
      stale.name = "Unsaved"

      expect(stale.approve_if_pending!(by: create(:user, :admin))).to be(false)

      expect(stale.name).to eq("Unsaved")
      expect([stale.status, stale.booking_status_id]).to eq(["pending", @pending_status.id])
    end
  end

  describe "a booking claimed by an approval" do
    it "reads the approval stamp it just stored" do
      booking = create(:sub_space_booking)
      admin = create(:user, :admin)

      booking.approve_if_pending!(by: admin)

      expect([booking.approved_by_id, booking.approved_at]).to eq([admin.id, BookingClock::NOW])
    end
  end

  describe "the end of a booking" do
    def stored(start_time:, end_time:)
      made = create(:sub_space_booking, start_time: start_time, end_time: start_time + 1.hour)
      made.update_columns(end_time: end_time)
      described_class.find(made.id)
    end

    it "has passed once the current minute reaches it" do
      booking = stored(start_time: 1.hour.ago, end_time: Time.current)

      expect(booking.update(end_time: 1.hour.from_now)).to be(false)
      expect(booking.errors.of_kind?(:end_time, :booking_ended)).to be(true)
    end

    it "has not passed for an older booking that stored none" do
      booking = stored(start_time: 1.hour.ago, end_time: nil)

      expect(booking.update(end_time: 1.hour.from_now)).to be(true)
    end
  end

  describe "state predicates" do
    it "answers true only for the booking's own state" do
      booking = create(:sub_space_booking)
      expect([booking.pending?, booking.approved?, booking.declined?]).to eq([true, false, false])

      booking.change_status!(@declined_status)
      expect([booking.pending?, booking.approved?, booking.declined?]).to eq([false, false, true])
    end

    it "reads the row's pending when the status is missing" do
      expect(described_class.current_status(nil, "pending")).to eq("pending")
    end
  end

  describe ".start_in_past?" do
    it "judges against the current minute when no time is given" do
      expect(described_class.start_in_past?(1.minute.ago)).to be(true)
      expect(described_class.start_in_past?(Time.current)).to be(false)
      expect(described_class.start_in_past?(nil)).to be(false)

      travel_to(BookingClock::NOW + 30.seconds)
      expect(described_class.start_in_past?(BookingClock::NOW)).to be(false)
    end
  end

  describe "#details_changing?" do
    let(:booking) { create(:sub_space_booking, start_time: 1.day.from_now, end_time: 1.day.from_now + 1.hour) }

    def changed(**attrs)
      record = described_class.find(booking.id)
      record.assign_attributes(attrs)
      record.details_changing?
    end

    it "is true for a new time, room, title or description" do
      expect(changed(end_time: 1.day.from_now + 2.hours)).to be(true)
      expect(changed(sub_space: create(:sub_space))).to be(true)
      expect(changed(name: "Renamed")).to be(true)
      expect(changed(description: "Other")).to be(true)
    end

    it "is false when nothing the booker was told about changes" do
      expect(changed).to be(false)
      expect(changed(blocking: true, public: true)).to be(false)
    end
  end

  describe "a time left out" do
    let(:room) { create(:sub_space) }

    def errors_of(booking)
      booking.valid?
      booking.errors.map { |error| [error.attribute, error.type] }
    end

    it "is reported as missing and nothing else, on a new booking" do
      booking = described_class.new(sub_space: room, booking_status: @pending_status, name: "N", description: "D",
                                    start_time: 1.day.from_now)
      expect(errors_of(booking)).to eq([%i[end_time blank]])
      booking.assign_attributes(start_time: nil, end_time: 1.day.from_now)
      expect(errors_of(booking)).to eq([%i[start_time blank]])
    end

    it "is reported as missing when the end of a running booking is cleared" do
      running = create(:sub_space_booking, sub_space: room, start_time: 1.hour.ago, end_time: 1.hour.from_now)
      booking = described_class.find(running.id)
      booking.end_time = nil

      expect(errors_of(booking)).to eq([%i[end_time blank]])
    end
  end

  describe "an end moved before a later start" do
    it "is only refused for its order, not as ending in the past" do
      future = create(:sub_space_booking, start_time: 2.hours.from_now, end_time: 3.hours.from_now)
      booking = described_class.find(future.id)
      booking.end_time = 1.hour.ago

      expect(booking).not_to be_valid
      expect(booking.errors.map(&:type)).to eq([:before_start])
    end
  end

  describe ".authorizer" do
    it "is the service account's credentials" do
      credentials = Object.new
      allow(GoogleCalendar::ServiceAccount).to receive(:authorizer).and_return(credentials)

      expect(described_class.authorizer).to equal(credentials)
    end
  end
end
