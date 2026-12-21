# frozen_string_literal: true

require "rails_helper"

# RecurringBooking holds NO columns beyond timestamps — it is a group handle:
# sub space bookings point at it via recurring_booking_id. Its has_many
# dependent: :destroy cascade never actually completes (FK constraint, see below).

RSpec.describe RecurringBooking, :booking_clock, type: :model do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
  end

  it "can be saved empty (no validations) and survives alone" do
    recurring = described_class.create!
    expect(described_class.exists?(recurring.id)).to be(true)
    expect(recurring.sub_space_bookings).to be_empty
  end

  # destroying a group deletes nothing: each booking's status row refuses its destroy while the booking
  # points at it, so the group's destroy is refused.
  it "destroy is refused and deletes NOTHING" do
    recurring = described_class.create!
    bookings = 3.times.map {
      create(:sub_space_booking, :with_old_status_row, recurring_booking: recurring,
             start_time: DateTime.parse("2027-03-03 10:00"),
             end_time: DateTime.parse("2027-03-03 11:00"))
    }
    expect(recurring.sub_space_bookings.count).to eq(3)

    expect(recurring.destroy).to be(false)
    expect(described_class.exists?(recurring.id)).to be(true)
    expect(SubSpaceBooking.where(id: bookings.map(&:id)).count).to eq(3)
    expect(SubSpaceBookingStatus.where(sub_space_booking_id: bookings.map(&:id)).count).to eq(3)
  end

  describe ".book_all" do
    let(:user) { create(:user, :regular_user) }
    let(:room) { create(:sub_space, approval_required: false) }

    def occurrence(day, name: "Series")
      SubSpaceBooking.new(sub_space: room, user: user, name: name, description: "D",
                          start_time: Time.zone.parse("#{day} 10:00"), end_time: Time.zone.parse("#{day} 11:00"))
        .tap { |booking| booking.reference_time = Time.zone.parse("2027-02-01 09:00") }
    end

    it "saves every occurrence in one group when none is refused" do
      bookings = %w[2027-03-03 2027-03-10].map { |day| occurrence(day) }

      expect(described_class.book_all(bookings, by: user) { nil }).to eq([])
      expect(SubSpaceBooking.where(name: "Series").map(&:recurring_booking_id).uniq.size).to eq(1)
      expect(described_class.count).to eq(1)
    end

    it "returns the refused occurrences and saves none when the block refuses one" do
      bookings = %w[2027-03-03 2027-03-10 2027-03-17].map { |day| occurrence(day) }
      refusal = SubSpaceBooking::Refusal.coded("TimeSlot", "taken")

      refused = described_class.book_all(bookings, by: user) { |booking| refusal if booking == bookings[1] }

      expect(refused).to eq([described_class::Refused.new(booking: bookings[1], refusal: refusal)])
      expect(SubSpaceBooking.where(name: "Series")).to be_empty
      expect(described_class.count).to eq(0)
    end

    it "refuses an occurrence the record's own checks reject and saves none" do
      bookings = [occurrence("2027-03-03"), occurrence("2027-03-10", name: "")]

      refused = described_class.book_all(bookings, by: user) { nil }

      expect(refused.map(&:booking)).to eq([bookings.last])
      expect(refused.first.refusal.errors).to eq(["Name This field is required."])
      expect(SubSpaceBooking.where(sub_space: room)).to be_empty
    end

    it "saves none of the series when the caller already holds a transaction" do
      bookings = %w[2027-03-03 2027-03-10].map { |day| occurrence(day) }
      refusal = SubSpaceBooking::Refusal.coded("TimeSlot", "taken")

      described_class.transaction do
        described_class.book_all(bookings, by: user) { |booking| refusal if booking == bookings.last }
      end

      expect(SubSpaceBooking.where(name: "Series")).to be_empty
      expect(described_class.count).to eq(0)
    end

    it "lets the check of a later occurrence see the earlier ones already saved" do
      bookings = %w[2027-03-03 2027-03-10].map { |day| occurrence(day) }
      seen = []

      described_class.book_all(bookings, by: user) { seen.push(SubSpaceBooking.where(sub_space: room).count) && nil }

      expect(seen).to eq([0, 1])
    end
  end
end
