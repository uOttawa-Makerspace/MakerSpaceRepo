# frozen_string_literal: true

require "rails_helper"

# The mail sent when an admin approves or declines a pending booking, one at a time
# (SubSpaceBookingController#approve and #decline) or several at once (#bulk_approve_decline, which the
# series approval also uses): the booker is told the decision. A room block (an admin closing the room, for
# example a member's pending booking an admin turned into a block) mails nobody.
RSpec.describe "Sub space booking decision mail",
  :booking_clock,
  type: :request,
  mutant_expression: ["SubSpaceBookingController#approve", "SubSpaceBookingController#decline",
                      "SubSpaceBookingController#bulk_approve_decline",
                      "SubSpaceBookingController#apply_bulk_booking_status"] do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
    ActionMailer::Base.deliveries.clear
    log_in!(admin)
  end

  let(:room) { create(:sub_space, space: create(:space), name: "Laser Room") }
  let(:admin) { create(:user, :admin, booking_approval: true, email: "booking.admin@example.com") }
  let(:booker) { create(:user, :regular_user, booking_approval: true, email: "pat.booker@example.com") }

  def pending_booking(blocking: false, day: "2027-04-03")
    create(:sub_space_booking, sub_space: room, user: booker, blocking: blocking,
                               start_time: Time.zone.parse("#{day} 10:00"),
                               end_time: Time.zone.parse("#{day} 11:00")).tap do |booking|
      booking.change_status!(@pending_status)
    end
  end

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  def bulk(decision, bookings)
    perform_enqueued_jobs do
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: bookings.map(&:id), bulk_status: decision }
    end
  end

  def delivered
    ActionMailer::Base.deliveries.map { |mail| [mail.to, mail.subject] }
  end

  describe "approving one booking" do
    it "mails the booker that the booking was approved" do
      booking = pending_booking
      perform_enqueued_jobs { put sub_space_booking_approve_path(sub_space_booking_id: booking.id) }

      expect(booking.reload.booking_status_id).to eq(@approved_status.id)
      expect(delivered).to eq([[["pat.booker@example.com"], "Booking approved"]])
    end

    it "approves a room block and mails nobody" do
      block = pending_booking(blocking: true)
      perform_enqueued_jobs { put sub_space_booking_approve_path(sub_space_booking_id: block.id) }

      expect(flash[:notice]).to eq("Booking for Laser Room approved successfully.")
      expect(block.reload.booking_status_id).to eq(@approved_status.id)
      expect(delivered).to be_empty
    end
  end

  describe "declining one booking" do
    it "mails the booker that the booking was declined" do
      booking = pending_booking
      perform_enqueued_jobs { put sub_space_booking_decline_path(sub_space_booking_id: booking.id) }

      expect(booking.reload.booking_status_id).to eq(@declined_status.id)
      expect(delivered).to eq([[["pat.booker@example.com"], "Booking declined"]])
    end

    it "declines a room block and mails nobody" do
      block = pending_booking(blocking: true)
      perform_enqueued_jobs { put sub_space_booking_decline_path(sub_space_booking_id: block.id) }

      expect(block.reload.booking_status_id).to eq(@declined_status.id)
      expect(delivered).to be_empty
    end
  end

  describe "deciding several bookings at once" do
    it "approves a booking and a block together and mails only the booking's booker" do
      booking = pending_booking
      block = pending_booking(blocking: true, day: "2027-04-10")
      bulk("approve", [booking, block])

      expect(flash[:notice]).to eq("Bookings approved successfully.")
      expect([booking, block].map { |row| row.reload.booking_status_id }).to eq([@approved_status.id] * 2)
      expect(delivered).to eq([[["pat.booker@example.com"], "Booking approved"]])
    end

    it "declines a booking and a block together and mails only the booking's booker" do
      booking = pending_booking
      block = pending_booking(blocking: true, day: "2027-04-10")
      bulk("decline", [booking, block])

      expect(flash[:notice]).to eq("Bookings declined successfully.")
      expect(flash[:alert]).to be_nil
      expect([booking, block].map { |row| row.reload.booking_status_id }).to eq([@declined_status.id] * 2)
      expect(delivered).to eq([[["pat.booker@example.com"], "Booking declined"]])
    end
  end

  describe "declining several bookings at once" do
    it "says how many were already decided" do
      decided = pending_booking
      decided.change_status!(@approved_status)
      bulk("decline", [decided, pending_booking(day: "2027-04-10")])

      expect(flash[:alert]).to eq("1 selected booking(s) were no longer pending and were skipped.")
    end
  end

  describe "approving several bookings at once" do
    let(:other_admin) { create(:user, :admin) }

    # Another admin approves the booking after this request read the pending ones and before it writes.
    def approved_meanwhile(booking)
      allow_any_instance_of(SubSpaceBooking).to receive(:approvable_by?).and_wrap_original do |original, user|
        SubSpaceBooking.find(booking.id).approve_if_pending!(by: other_admin) if original.receiver.id == booking.id
        original.call(user)
      end
    end

    it "stores who approved each booking and when" do
      booking = pending_booking
      travel_to(BookingClock::NOW + 1.hour)
      bulk("approve", [booking])

      expect(booking.reload).to have_attributes(
        status: "approved", booking_status_id: @approved_status.id, approved_by_id: admin.id,
        approved_at: BookingClock::NOW + 1.hour, updated_at: BookingClock::NOW + 1.hour
      )
    end

    it "changes the selected bookings only" do
      selected = pending_booking
      other = pending_booking(day: "2027-04-10")
      bulk("approve", [selected])

      expect(flash[:alert]).to be_nil
      expect([selected, other].map { |row| row.reload.status }).to eq(%w[approved pending])
    end

    it "counts the admin's own booking that was already decided as skipped, not as their own" do
      mine = pending_booking
      mine.update_columns(user_id: admin.id)
      mine.change_status!(@approved_status)
      bulk("approve", [mine])

      expect(flash[:alert]).to eq("1 selected booking(s) were no longer pending and were skipped.")
    end

    # One order for every bulk action, so two of them cannot wait on each other.
    it "decides them in the order they were made, however the database stores them" do
      first = pending_booking
      second = pending_booking(day: "2027-04-10")
      first.update_columns(name: "rewritten") # moves its row behind the second one in the table
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: [second.id, first.id], bulk_status: "approve" }

      mailed = enqueued_jobs.map { |job| job["arguments"].last["args"].first }
      expect(mailed).to eq([first.id, second.id])
    end

    it "approves none of them when one cannot be approved" do
      first = pending_booking
      second = pending_booking(day: "2027-04-10")
      allow_any_instance_of(SubSpaceBooking).to receive(:approve_if_pending!).and_wrap_original do |original, **kwargs|
        raise ActiveRecord::StatementInvalid, "refused for the spec" if original.receiver.id == second.id

        original.call(**kwargs)
      end

      bulk("approve", [first, second])

      expect(response).to have_http_status(:internal_server_error)
      expect([first, second].map { |row| row.reload.status }).to eq(%w[pending pending])
      expect(delivered).to be_empty
    end

    it "leaves a booking another request approved first and mails only the other booker" do
      taken = pending_booking
      open = pending_booking(day: "2027-04-10")
      approved_meanwhile(taken)
      bulk("approve", [taken, open])

      expect(taken.reload.approved_by_id).to eq(other_admin.id)
      expect(open.reload.approved_by_id).to eq(admin.id)
      expect(delivered).to eq([[["pat.booker@example.com"], "Booking approved"]])
      expect(flash[:notice]).to eq("Bookings approved successfully.")
      expect(flash[:alert]).to eq("1 selected booking(s) were no longer pending and were skipped.")
    end

    it "mails nobody when every booking was approved by another request first" do
      taken = pending_booking
      approved_meanwhile(taken)
      bulk("approve", [taken])

      expect(delivered).to be_empty
      expect(flash[:notice]).to be_nil
      expect(flash[:alert]).to eq("1 selected booking(s) were no longer pending and were skipped.")
    end
  end
end
