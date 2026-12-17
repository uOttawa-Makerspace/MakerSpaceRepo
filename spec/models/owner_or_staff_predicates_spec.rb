# frozen_string_literal: true

require "rails_helper"

# The "owner, or staff/admin" rules the controllers ask the models. Each model keeps its own rule: some admit
# staff, some only admins, some only the owner and an admin.
RSpec.describe "Owner and role predicates", type: :model do
  let(:owner) { build_stubbed(:user, :regular_user) }
  let(:other) { build_stubbed(:user, :regular_user) }
  let(:staff) { build_stubbed(:user, :staff) }
  let(:admin) { build_stubbed(:user, :admin) }
  let(:guest) { User.new }

  def verdicts(record, predicate)
    { owner:, other:, staff:, admin:, guest: }.transform_values { |user| record.public_send(predicate, user) }
  end

  let(:owner_or_admin) { { owner: true, other: false, staff: false, admin: true, guest: false } }
  let(:owner_or_staff) { { owner: true, other: false, staff: true, admin: true, guest: false } }
  let(:owner_only) { { owner: true, other: false, staff: false, admin: false, guest: false } }

  it "Comment#deletable_by?: author or admin" do
    expect(verdicts(Comment.new(user_id: owner.id), :deletable_by?)).to eq(owner_or_admin)
  end

  it "ProjectProposal#editable_by?: owner or admin; a proposal with no owner only for an admin" do
    expect(verdicts(ProjectProposal.new(user_id: owner.id), :editable_by?)).to eq(owner_or_admin)
    expect(verdicts(ProjectProposal.new, :editable_by?)).to eq(owner_or_admin.merge(owner: false))
  end

  it "ProjectJoin#removable_by?: the member or an admin" do
    expect(verdicts(ProjectJoin.new(user_id: owner.id), :removable_by?)).to eq(owner_or_admin)
    expect(verdicts(ProjectJoin.new, :removable_by?)).to eq(owner_or_admin.merge(owner: false))
  end

  it "JobOrder#tasks_managed_by?: owner or admin, not staff" do
    expect(verdicts(JobOrder.new(user_id: owner.id), :tasks_managed_by?)).to eq(owner_or_admin)
    expect(verdicts(JobOrder.new, :tasks_managed_by?)).to eq(owner_or_admin.merge(owner: false))
  end

  it "JobOrder#accessible_by?: owner or staff; an order with no owner only for staff" do
    expect(verdicts(JobOrder.new(user_id: owner.id), :accessible_by?)).to eq(owner_or_staff)
    expect(verdicts(JobOrder.new, :accessible_by?)).to eq(owner_or_staff.merge(owner: false))
    expect(JobOrder.new(user_id: owner.id).accessible_by?(nil)).to be(false)
  end

  it "SubSpaceBooking#managed_by?: owner or admin, not staff" do
    expect(verdicts(SubSpaceBooking.new(user_id: owner.id), :managed_by?)).to eq(owner_or_admin)
  end

  describe "SubSpaceBooking#editable_by?" do
    let(:booking) { SubSpaceBooking.new(user_id: owner.id) }

    it "lets everyone in for a booking that is neither pending nor approved" do
      allow(booking).to receive_messages(pending?: false, approved?: false)
      expect(verdicts(booking, :editable_by?).values).to all(be(true))
    end

    it "lets only the owner and admins in while it is pending" do
      allow(booking).to receive_messages(pending?: true, approved?: false)
      expect(verdicts(booking, :editable_by?)).to eq(owner_or_admin)
    end

    it "lets only admins in once it is approved" do
      allow(booking).to receive_messages(pending?: false, approved?: true)
      expect(verdicts(booking, :editable_by?)).to eq(owner_or_admin.merge(owner: false))
    end
  end

  it "VolunteerTask#completable_by?: creator or staff; a task with no creator only for staff" do
    expect(verdicts(VolunteerTask.new(user_id: owner.id), :completable_by?)).to eq(owner_or_staff)
    expect(verdicts(VolunteerTask.new, :completable_by?)).to eq(owner_or_staff.merge(owner: false))
  end

  it "Exam#viewable_by?: the exam's user or staff" do
    expect(verdicts(Exam.new(user_id: owner.id), :viewable_by?)).to eq(owner_or_staff)
    expect(verdicts(Exam.new, :viewable_by?)).to eq(owner_or_staff.merge(owner: false))
  end

  it "LockerRental#accessible_by?: the renter or staff" do
    expect(verdicts(LockerRental.new(rented_by_id: owner.id), :accessible_by?)).to eq(owner_or_staff)
  end

  it "owner-or-admin predicates refuse a missing user" do
    pending_booking = SubSpaceBooking.new(user_id: owner.id)
    allow(pending_booking).to receive_messages(pending?: true, approved?: false)
    checks = [
      [Comment.new(user_id: owner.id), :deletable_by?],
      [ProjectProposal.new(user_id: owner.id), :editable_by?],
      [ProjectJoin.new(user_id: owner.id), :removable_by?],
      [JobOrder.new(user_id: owner.id), :tasks_managed_by?],
      [SubSpaceBooking.new(user_id: owner.id), :managed_by?],
      [pending_booking, :editable_by?],
      [KeyRequest.new(user_id: owner.id), :viewable_by?],
      [KeyCertification.new(user_id: owner.id), :viewable_by?]
    ]
    expect(checks.map { |record, predicate| record.public_send(predicate, nil) }).to all(be(false))
  end

  it "Ownable: no user, no owner and a user without an id own nothing; LockerRental's owner is the renter" do
    expect(Comment.new(user_id: owner.id).owned_by?(nil)).to be(false)
    expect(Comment.new.owned_by?(guest)).to be(false)
    expect(LockerRental.new(rented_by_id: owner.id).owned_by?(owner)).to be(true)
    expect(LockerRental.new.owned_by?(owner)).to be(false)
  end

  it "KeyRequest#owned_by? and #viewable_by?: the owner; the owner or an admin" do
    request = KeyRequest.new(user_id: owner.id)
    expect(verdicts(request, :owned_by?)).to eq(owner_only)
    expect(verdicts(request, :viewable_by?)).to eq(owner_or_admin)
  end

  it "KeyCertification#owned_by? and #viewable_by?: the owner; the owner or an admin" do
    certification = KeyCertification.new(user_id: owner.id)
    expect(verdicts(certification, :owned_by?)).to eq(owner_only)
    expect(verdicts(certification, :viewable_by?)).to eq(owner_or_admin)
  end
end
