# frozen_string_literal: true

require "rails_helper"

# Real second connections with a deterministic interleaving (see rfid_link_concurrency_spec). Two faculty checks
# for one user that both find no grant (a tap and a staff check from the profile) must leave one membership, and
# both must answer with it. A payment made at the same moment takes its turn on the member's row too, so it starts
# after the grant.
RSpec.describe User::UoengConcern, "faculty grant under concurrency", type: :model do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(UoengProfile, Membership, MembershipTier, User) }
  let!(:member) { create(:user, :regular_user, faculty: "Engineering") }
  let!(:faculty) do
    MembershipTier.create!(title_en: "Faculty membership", title_fr: "Adhésion de la faculté", duration: 121,
                           internal_price: 0, external_price: 0, hidden: true)
  end

  after { delete_created_since_mark(UoengProfile, Membership, MembershipTier, User) }

  it "grants one membership when two checks run at once" do
    first = nil
    paused = Queue.new
    resume = Queue.new
    # Called while the grant is created (the membership's start date), after the lookup found none.
    allow(Membership).to receive(:calculate_end_date).and_wrap_original do |original, *args|
      if Thread.current == first
        first = nil
        paused << true
        ThreadPause.park(resume)
      end
      original.call(*args)
    end

    one = in_thread do
      first = Thread.current
      User.find(member.id).validate_uoeng_membership
    end
    ThreadPause.await(paused)
    two = in_thread { User.find(member.id).validate_uoeng_membership }
    # The first check keeps the member's lock until its grant is stored, so the second one waits for it; only then is
    # the first let go.
    deadline = Time.current + ThreadPause::AWAIT_TIMEOUT
    Thread.pass until blocked_backends.positive? || !two.alive? || Time.current > deadline
    expect(two).to be_alive
    resume << true

    expect(two.value).to be_a(Membership)
    expect(one.value).to eq(two.value)
    expect(Membership.where(user_id: member.id).count).to eq(1)
  end

  # The unique index on paid grants decides between writers that do not take turns.
  it "answers with the grant another writer stored after the lookup found none" do
    stored = nil
    allow(Membership).to receive(:calculate_end_date).and_wrap_original do |original, *args|
      stored ||= in_thread do
        Membership.create!(user_id: member.id, membership_tier: faculty, status: "paid",
                           start_date: Time.current, end_date: Semester.current.end_of_term)
      end.value
      original.call(*args)
    end

    expect(User.find(member.id).validate_uoeng_membership).to eq(stored)
    expect(Membership.where(user_id: member.id).pluck(:id)).to eq([stored.id])
  end

  it "makes a payment made at the same moment wait for the grant, so the two terms do not overlap" do
    paid = MembershipTier.create!(title_en: "A month", title_fr: "Un mois", duration: 30.days.to_i,
                                  internal_price: 1, external_price: 1)
    pending = create(:membership, user: member, membership_tier: paid, status: "pending",
                                  start_date: nil, end_date: nil)

    while_another_writes(-> { User.find(member.id).validate_uoeng_membership }) do
      Membership.find(pending.id).mark_paid_if_pending
    end

    grant = Membership.find_by!(user_id: member.id, membership_tier_id: faculty.id)
    expect(pending.reload.start_date).to eq(grant.end_date)
  end

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end
end
