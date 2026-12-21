# frozen_string_literal: true

require "rails_helper"

RSpec.describe SubSpaceBooking::StatusCheck, :booking_clock, type: :model do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
  end

  let!(:agreeing) { create(:sub_space_booking) }
  # Older code changed only the id: the row says approved, status still says pending.
  let!(:behind) { create(:sub_space_booking).tap { |b| b.update_columns(booking_status_id: @approved_status.id) } }

  def settlements
    ActiveRecord::Base.connection.select_rows(
      "SELECT sub_space_booking_id, old_status, new_status FROM sub_space_booking_status_settlements ORDER BY id"
    )
  end

  it "lists the bookings whose status disagrees with their status row, and changes nothing" do
    expect(described_class.mismatches).to eq([[behind.id, "pending", "approved", :settle]])
    expect(behind.reload.status).to eq("pending")
    expect(settlements).to be_empty
  end

  it "leaves out a booking without a status row and one whose row stands for no status" do
    agreeing.update_columns(booking_status_id: nil)
    other = create(:sub_space_booking)
    other.update_columns(booking_status_id: BookingStatus.create!(name: "Ghost").id)

    expect(described_class.mismatches.map(&:first)).to eq([behind.id])
  end

  it "copies the row's status into status, recording each change, and leaves the others alone" do
    updated_at = behind.reload.updated_at

    expect(described_class.settle!).to eq([[behind.id, "pending", "approved"]])

    expect(behind.reload.status).to eq("approved")
    expect(behind.updated_at).to eq(updated_at)
    expect(agreeing.reload.status).to eq("pending")
    expect(settlements).to eq([[behind.id, "pending", "approved"]])
    expect(described_class.mismatches).to be_empty
  end

  it "never moves a decision back: a decided status over a pending row is kept, approved against declined is a conflict" do
    kept = create(:sub_space_booking)
    kept.update_columns(status: "approved")
    conflict = create(:sub_space_booking)
    conflict.update_columns(status: "declined", booking_status_id: @approved_status.id)

    expect(described_class.mismatches).to eq(
      [[behind.id, "pending", "approved", :settle], [kept.id, "approved", "pending", :kept],
       [conflict.id, "declined", "approved", :conflict]]
    )
    expect(described_class.settle!).to eq([[behind.id, "pending", "approved"]])
    expect(kept.reload.status).to eq("approved")
    expect(conflict.reload.status).to eq("declined")
    expect(settlements).to eq([[behind.id, "pending", "approved"]])
  end

  it "settles nothing more when run again" do
    described_class.settle!

    expect(described_class.settle!).to eq([])
    expect(settlements.size).to eq(1)
  end
end
