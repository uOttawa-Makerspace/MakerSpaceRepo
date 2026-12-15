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
                      "SubSpaceBookingController#bulk_approve_decline"] do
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
      expect(delivered).to eq([[["pat.booker@example.com"], "MakerRepo - Réservation refusée // Booking declined"]])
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
      expect([booking, block].map { |row| row.reload.booking_status_id }).to eq([@declined_status.id] * 2)
      expect(delivered).to eq([[["pat.booker@example.com"], "MakerRepo - Réservation refusée // Booking declined"]])
    end
  end
end
