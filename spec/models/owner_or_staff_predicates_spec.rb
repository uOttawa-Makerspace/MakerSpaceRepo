# frozen_string_literal: true

require "rails_helper"

# The "owner, or staff/admin" rules the controllers ask the models. Each model keeps its own rule: some admit
# staff, some only admins, some only the owner and an admin.
RSpec.describe "Owner and role predicates", type: :model,
                                              mutant_expression: ["Ownable*",
                                                                  "Comment#deletable_by?",
                                                                  "Exam#viewable_by?",
                                                                  "KeyCertification#viewable_by?",
                                                                  "KeyRequest#viewable_by?",
                                                                  "ProjectJoin#removable_by?",
                                                                  "ProjectProposal#editable_by?",
                                                                  "JobOrder#tasks_managed_by?",
                                                                  "JobOrder#accessible_by?",
                                                                  "JobOrder#editable_by_owner?",
                                                                  "JobOrder#deletable_by?",
                                                                  "SubSpaceBooking#editable_by?",
                                                                  "SubSpaceBooking#managed_by?",
                                                                  "SubSpaceBooking#details_visible_to?",
                                                                  "VolunteerTask#completable_by?",
                                                                  "LockerRental#accessible_by?",
                                                                  "LockerRental#owner_key"] do
  include JobOrderSpecHelpers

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

  describe "Ownable" do
    let(:comment) { Comment.new(user_id: owner.id) }
    let(:unowned) { Comment.new }

    it "owned_by?: true only for the owner, and exactly true or false" do
      expect(verdicts(comment, :owned_by?)).to eq(owner_only)
    end

    it "no user and a guest without an id own nothing, even a record with no owner" do
      [nil, guest].each do |nobody|
        expect(comment.owned_by?(nobody)).to be(false)
        expect(unowned.owned_by?(nobody)).to be(false)
      end
    end

    it "a record with no owner is owned by no signed-in user" do
      expect(verdicts(unowned, :owned_by?).values).to all(be(false))
    end

    it "owned_or_administered_by?: the owner or an admin, never staff, exactly true or false" do
      expect(verdicts(comment, :owned_or_administered_by?)).to eq(owner_or_admin)
      expect(verdicts(unowned, :owned_or_administered_by?)).to eq(owner_or_admin.merge(owner: false))
    end

    it "owned_or_staffed_by?: the owner or staff, exactly true or false" do
      expect(verdicts(comment, :owned_or_staffed_by?)).to eq(owner_or_staff)
      expect(verdicts(unowned, :owned_or_staffed_by?)).to eq(owner_or_staff.merge(owner: false))
    end

    it "the combined rules answer false, not nil, for no user and for a guest" do
      [nil, guest].each do |nobody|
        expect(comment.owned_or_administered_by?(nobody)).to be(false)
        expect(comment.owned_or_staffed_by?(nobody)).to be(false)
      end
    end

    it "a model that overrides owner_key (a locker rental's renter) is owned through that key, not user_id" do
      rental = LockerRental.new(rented_by_id: owner.id)
      expect(verdicts(rental, :owned_by?)).to eq(owner_only)
      expect(LockerRental.new.owned_by?(owner)).to be(false)
      expect(rental.send(:owner_key)).to eq(:rented_by_id)
      expect(comment.send(:owner_key)).to eq(:user_id)
    end
  end

  it "staff predicates refuse a missing user and a guest" do
    checks = [
      [Exam.new(user_id: owner.id), :viewable_by?],
      [VolunteerTask.new(user_id: owner.id), :completable_by?],
      [JobOrder.new(user_id: owner.id), :accessible_by?],
      [LockerRental.new(rented_by_id: owner.id), :accessible_by?]
    ]
    expect(checks.map { |record, predicate| record.public_send(predicate, nil) }).to all(be(false))
    expect(checks.map { |record, predicate| record.public_send(predicate, guest) }).to all(be(false))
  end

  describe "SubSpaceBooking#details_visible_to?" do
    let(:booking) { SubSpaceBooking.new(user_id: owner.id, public: false, blocking: false) }

    it "shows a public booking to everyone" do
      booking.public = true
      expect(verdicts(booking, :details_visible_to?).values).to all(be(true))
    end

    it "shows a private booking to its owner and admins" do
      expect(verdicts(booking, :details_visible_to?)).to eq(owner_or_admin)
    end

    it "hides a private blocking booking from its owner; admins still see it" do
      booking.blocking = true
      expect(verdicts(booking, :details_visible_to?)).to eq(owner_or_admin.merge(owner: false))
    end
  end

  it "SubSpaceBooking#managed_by? and #editable_by? refuse a guest" do
    booking = SubSpaceBooking.new(user_id: owner.id)
    expect(booking.managed_by?(guest)).to be(false)
    expect(booking.managed_by?(nil)).to be(false)
    allow(booking).to receive_messages(pending?: true, approved?: false)
    expect(booking.editable_by?(guest)).to be(false)
  end

  describe "JobOrder#editable_by_owner? and #deletable_by?" do
    let(:order) { JobOrder.new(user_id: owner.id) }

    before { seed_job_statuses! }

    it "lets the owner change the order only before it is quoted" do
      expect(order.editable_by_owner?(owner, JobStatus.draft)).to be(true)
      expect(order.editable_by_owner?(owner, JobStatus.staff_approval)).to be(true)
      expect(order.editable_by_owner?(owner, JobStatus.completed)).to be(false)
      expect(order.editable_by_owner?(owner, nil)).to be(false)
      expect(order.editable_by_owner?(other, JobStatus.draft)).to be(false)
      expect(order.editable_by_owner?(guest, JobStatus.draft)).to be(false)
      expect(order.editable_by_owner?(nil, JobStatus.draft)).to be(false)
    end

    it "lets an admin delete in any status, the owner only while editable, and nobody else" do
      expect(order.deletable_by?(admin, JobStatus.completed)).to be(true)
      expect(order.deletable_by?(admin, nil)).to be(true)
      expect(order.deletable_by?(owner, JobStatus.draft)).to be(true)
      expect(order.deletable_by?(owner, JobStatus.completed)).to be(false)
      expect(order.deletable_by?(staff, JobStatus.draft)).to be(false)
      expect(order.deletable_by?(other, JobStatus.draft)).to be(false)
      expect(order.deletable_by?(guest, JobStatus.draft)).to be(false)
    end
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
