# frozen_string_literal: true

require "rails_helper"

# A write that takes turns on a member's row locks it in User::GUARD_LOCK_MODE: two of them still take turns, and
# neither waits for a row that only refers to the member, which is what a foreign key check holds. A lock that does
# leaves two staff members who act on each other's accounts waiting for each other, and the database ends one.
RSpec.shared_context "a member's row" do
  self.use_transactional_tests = false

  # Referring rows first: they are deleted in this order.
  let(:rows) do
    [UserBookingApproval, Membership::DuplicateClosure, Membership, MembershipTier, VolunteerTaskRequest,
     VolunteerTask, Certification, TrainingSession, Training, Skill, Space, Program, User]
  end

  before { mark_ids(*rows) }
  let!(:admin) { create(:user, :admin) }
  let!(:member) { create(:user, :regular_user, booking_approval: false) }
  let!(:tier) do
    MembershipTier.find_by(title_en: "Custom Membership") || create(:membership_tier, title_en: "Custom Membership")
  end

  after do
    delete_join_rows_since_mark(:spaces_trainings, :space_id, Space)
    delete_created_since_mark(*rows)
  end

  def member_again
    User.find(member.id)
  end
end

# `write` makes the change, and `expect_written` says what it left behind.
RSpec.shared_examples "a write that takes its turn on the member's row" do
  it "does not wait for a row that refers to the member" do
    while_another_refers_to(member) { write }

    expect_written
  end

  it "waits for another write on the member's row" do
    other = -> { User.where(id: member.id).lock(User::GUARD_LOCK_MODE).load }

    while_another_writes(other) { write }

    expect_written
  end
end

RSpec.describe User, type: :model do
  include_context "a member's row"

  def pending_request
    member_again.request_booking_access(comments: "For a course", identity: "GNG").tap do |request|
      expect(request).to be_persisted
    end
  end

  describe "#request_booking_access" do
    def write = member_again.request_booking_access(comments: "For a course", identity: "GNG")

    def expect_written = expect(UserBookingApproval.where(user_id: member.id).count).to(eq(1))

    it_behaves_like "a write that takes its turn on the member's row"
  end

  describe "#approve_booking_access" do
    def write = member_again.approve_booking_access(by: admin)

    def expect_written = expect(member.reload.booking_approval).to(be(true))

    it_behaves_like "a write that takes its turn on the member's row"

    describe "by two staff members for each other at the same moment" do
      let!(:first_staff) { create(:user, :staff, booking_approval: false) }
      let!(:second_staff) { create(:user, :staff, booking_approval: false) }

      # Each approval parks with its member's row locked, before it writes anything that names the approver.
      def hold_each_after_its_lock(locked, resume)
        allow_any_instance_of(User).to receive(:approvable_booking_request).and_wrap_original do |original, *args|
          locked << true
          ThreadPause.park(resume)
          original.call(*args)
        end
      end

      it "grants both" do
        locked = Queue.new
        resume = Queue.new
        hold_each_after_its_lock(locked, resume)
        sides = [[first_staff, second_staff], [second_staff, first_staff]].map do |user, approver|
          in_thread { User.find(user.id).approve_booking_access(by: approver) }
        end
        ThreadPause.await_all(locked, 2)
        resume.close

        expect(sides.map(&:value).grep(StandardError)).to be_empty
        expect(User.where(id: [first_staff.id, second_staff.id]).pluck(:booking_approval)).to eq([true, true])
      end
    end
  end

  describe "#deny_booking_access" do
    let!(:request) { pending_request }

    def write = member_again.deny_booking_access(request, by: admin)

    def expect_written = expect(request.reload).to(be_declined)

    it_behaves_like "a write that takes its turn on the member's row"
  end

  describe "#apply_email_change" do
    let!(:token) { member.generate_email_change_token("moved@example.com") }

    def write = expect(member_again.apply_email_change(token)).to(eq(:changed))

    def expect_written = expect(member.reload.email).to(eq("moved@example.com"))

    it_behaves_like "a write that takes its turn on the member's row"

    it "reads the address again after its turn, and leaves one changed in the meantime" do
      other = -> { User.where(id: member.id).update_all(email: "first@example.com") }

      outcome = while_another_writes(other) { member_again.apply_email_change(token) }

      expect(outcome).not_to eq(:changed)
      expect(member.reload.email).to eq("first@example.com")
    end
  end

  describe "#confirm_email!" do
    before { member.update_columns(confirmed: false) }

    def write = member_again.confirm_email!

    def expect_written = expect(member.reload.confirmed).to(be(true))

    it_behaves_like "a write that takes its turn on the member's row"

    it "does nothing when the address was confirmed while it waited" do
      other = -> { member_again.confirm_email! }

      expect(while_another_writes(other) { member_again.confirm_email! }).to be_nil
    end
  end
end

RSpec.describe Membership, type: :model do
  include_context "a member's row"

  def memberships = Membership.where(user_id: member.id)

  describe ".grant_custom!" do
    def write = Membership.grant_custom!(member_again, 5, by: admin)

    def expect_written = expect(memberships.pluck(:status)).to(eq(["paid"]))

    it_behaves_like "a write that takes its turn on the member's row"
  end

  describe ".grant!" do
    def write = Membership.grant!(member_again, tier)

    def expect_written = expect(memberships.pluck(:status)).to(eq(["paid"]))

    it_behaves_like "a write that takes its turn on the member's row"
  end

  describe ".claim_pending" do
    def write = Membership.claim_pending(member_again, tier.id)

    def expect_written = expect(memberships.pluck(:status)).to(eq(["pending"]))

    it_behaves_like "a write that takes its turn on the member's row"
  end

  describe "#mark_paid_if_pending" do
    let!(:membership) do
      create(:membership, user: member, membership_tier: tier, status: "pending", start_date: nil, end_date: nil)
    end

    def write = Membership.find(membership.id).mark_paid_if_pending

    def expect_written = expect(membership.reload.status).to(eq("paid"))

    it_behaves_like "a write that takes its turn on the member's row"
  end
end

RSpec.describe Membership::DuplicateClosure, type: :model do
  include_context "a member's row"

  describe "#restore" do
    let!(:closure) do
      membership = create(:membership, user: member, membership_tier: tier, status: "failed",
                                       start_date: nil, end_date: nil)
      kept = create(:membership, user: member, membership_tier: tier)
      described_class.create!(membership: membership, kept_membership: kept, previous_status: "pending",
                              previous_updated_at: membership.updated_at,
                              marked_updated_at: membership.reload.updated_at)
    end

    def write = described_class.find(closure.id).restore

    def expect_written = expect(closure.membership.reload.status).to(eq("pending"))

    it_behaves_like "a write that takes its turn on the member's row"
  end
end

RSpec.describe VolunteerTaskRequest, type: :model do
  include_context "a member's row"

  describe ".file_for" do
    let!(:task) { create(:volunteer_task) }

    def write = VolunteerTaskRequest.file_for(member_again, task)

    def expect_written = expect(VolunteerTaskRequest.where(user_id: member.id).count).to(eq(1))

    it_behaves_like "a write that takes its turn on the member's row"
  end
end

RSpec.describe Certification, type: :model do
  include_context "a member's row"

  let!(:certification) { create(:certification, user: member) }

  def stored = Certification.unscoped.find(certification.id)

  def write = Certification.find(certification.id).deactivate(admin)

  def expect_written = expect(stored.active).to(be(false))

  describe "#lock_with_member!" do
    it_behaves_like "a write that takes its turn on the member's row"

    it "leaves an old certification that names no member to be refused" do
      certification.update_columns(user_id: nil)

      expect(write).to be(false)
      expect(stored.active).to be(true)
    end
  end

  describe "#deactivate" do
    it "holds the member's row until the change is written" do
      met = nil
      allow(certification).to receive(:update).and_wrap_original do |original, *args|
        met = in_thread { User.where(id: member.id).lock("#{User::GUARD_LOCK_MODE} NOWAIT").load }.value
        original.call(*args)
      end

      certification.deactivate(admin)

      expect(met).to be_a(ActiveRecord::LockWaitTimeout)
    end
  end
end
