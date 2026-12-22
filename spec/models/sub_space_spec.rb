# frozen_string_literal: true

require "rails_helper"

RSpec.describe SubSpace, type: :model do
  it { should belong_to(:space) }
  it { should have_many(:sub_space_bookings).dependent(:restrict_with_error) }

  describe "#display_name" do
    it "is the space's name alone when the room is named after its space" do
      room = SubSpace.new(space: Space.new(name: "Makerspace"), name: "Makerspace")

      expect(room.display_name).to eq("Makerspace")
    end

    it "is the space's name, a dash and the room's name otherwise" do
      room = SubSpace.new(space: Space.new(name: "Makerspace"), name: "Meeting room")

      expect(room.display_name).to eq("Makerspace - Meeting room")
    end
  end

  it "requires a name with a custom message (copied from Space)" do
    record = SubSpace.new(space: create(:space), name: "")
    expect(record).not_to be_valid
    expect(record.errors[:name]).to eq(["A name is required for the space"])
  end

  it "defaults to automatic approval, private bookings and no limits" do
    record = SubSpace.create!(space: create(:space), name: "Room")
    expect(record).to have_attributes(
      approval_required: false, default_public: false, max_automatic_approval_hour: nil,
      maximum_booking_duration: nil, maximum_booking_hours_per_week: nil
    )
  end

  it "allows duplicate names within a space (no uniqueness)" do
    space = create(:space)
    SubSpace.create!(space: space, name: "Room")
    expect(SubSpace.new(space: space, name: "Room")).to be_valid
  end

  # A room with bookings is never destroyed, and no booking or status is removed.
  it "cannot be destroyed while it has bookings" do
    create(:booking_status, :pending)
    room = create(:sub_space)
    create(:sub_space_booking, sub_space: room)
    expect(room.destroy).to be(false)
    expect(room.errors.full_messages.to_sentence).to include("bookings")
    expect(SubSpaceBooking.count).to eq(1)
    expect(described_class.exists?(room.id)).to be(true)
  end

  it "destroys when it has no bookings" do
    room = create(:sub_space)
    expect { room.destroy }.to change(SubSpace, :count).by(-1)
  end

  # The database refuses what the model refuses, so a delete that skips callbacks cannot remove a
  # room's bookings with it.
  describe "deleting without callbacks" do
    it "is refused by the database while the room has bookings, and keeps the bookings" do
      create(:booking_status, :pending)
      room = create(:sub_space)
      booking = create(:sub_space_booking, sub_space: room)
      # A savepoint, so the refused statement does not abort the example's own transaction.
      expect { described_class.transaction(requires_new: true) { room.delete } }.to raise_error(
        ActiveRecord::InvalidForeignKey
      )
      expect { described_class.transaction(requires_new: true) { described_class.where(id: room.id).delete_all } }
        .to raise_error(ActiveRecord::InvalidForeignKey)
      expect(described_class.exists?(room.id)).to be(true)
      expect(SubSpaceBooking.where(id: booking.id)).to exist
    end

    it "deletes a room that has no bookings" do
      room = create(:sub_space)
      expect { room.delete }.to change(SubSpace, :count).by(-1)
    end
  end
end
