# frozen_string_literal: true

require "rails_helper"

# Real second connections with a deterministic interleaving (see rfid_link_concurrency_spec). Two faculty checks
# for one user that both find no grant (a tap and a staff check from the profile) must leave one membership, and
# both must answer with it.
RSpec.describe User::UoengConcern, "faculty grant under concurrency", type: :model do
  self.use_transactional_tests = false

  let!(:member) { create(:user, :regular_user, faculty: "Engineering") }
  let!(:faculty) do
    MembershipTier.create!(title_en: "Faculty membership", title_fr: "Adhésion de la faculté", duration: 121,
                           internal_price: 0, external_price: 0, hidden: true)
  end

  after do
    UoengProfile.where(user_id: member.id).delete_all
    Membership.where(user_id: member.id).delete_all
    MembershipTier.where(id: faculty.id).delete_all
    User.unscoped.where(id: member.id).delete_all
  end

  it "grants one membership when two checks run at once" do
    first = nil
    paused = Queue.new
    resume = Queue.new
    # Called while the grant is created (the membership's start date), after the lookup found none.
    allow(Membership).to receive(:calculate_end_date).and_wrap_original do |original, *args|
      if Thread.current == first
        first = nil
        paused << true
        resume.pop(timeout: ThreadPause::PARKED_TIMEOUT)
      end
      original.call(*args)
    end

    one = in_thread do
      first = Thread.current
      User.find(member.id).validate_uoeng_membership
    end
    ThreadPause.await(paused)
    two = in_thread { User.find(member.id).validate_uoeng_membership }
    expect(two.value).to be_a(Membership)
    resume << true

    expect(one.value).to eq(two.value)
    expect(Membership.where(user_id: member.id).count).to eq(1)
  end
end
