# frozen_string_literal: true

require "rails_helper"

# The change history of member accounts: each admin action writes exactly one row, in its own transaction, and
# a refused, rolled-back or no-op action writes none.
RSpec.describe AdminChange, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:now) { Time.zone.local(2026, 11, 10, 14, 30) }
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }

  around { |example| travel_to(now) { example.run } }

  def held(*spaces) = spaces.map { |space| { id: space.id, name: space.name } }
  def rows = AdminChange.order(:id).map { |row| row.attributes.slice("subject_id", "actor_id", "action", "details") }
  def row(subject, action, actor: admin, **details)
    { "subject_id" => subject.id, "actor_id" => actor&.id, "action" => action,
      "details" => details.deep_stringify_keys }
  end

  describe "#description" do
    def words(action, details) = described_class.new(action: action, details: details.deep_stringify_keys).description

    it "names the roles before and after, and no role as such" do
      expect(words("role_changed", { from: "staff", to: "admin" })).to eq("Role changed from staff to admin")
      expect(words("role_changed", { from: nil, to: "" })).to eq("Role changed from no role to no role")
    end

    it "names the spaces added and removed" do
      details = { added: [{ id: 1, name: "Makerspace" }, { id: 2, name: "MTC" }], removed: [] }

      expect(words("spaces_changed", details)).to eq("Spaces added: Makerspace, MTC; removed: none")
      expect(words("spaces_changed", { added: [], removed: details[:added] }))
        .to eq("Spaces added: none; removed: Makerspace, MTC")
    end

    it "fills in the stored values of the other changes" do
      expect(words("membership_granted", { membership_id: 7, days: 5 }))
        .to eq("Custom membership #7 of 5 days granted")
    end

    it "reads a row that lacks the values as having none" do
      expect(words("role_changed", {})).to eq("Role changed from no role to no role")
      expect(words("spaces_changed", {})).to eq("Spaces added: none; removed: none")
      expect(words("flag_removed", {})).to eq("Flag removed (it had no text)")
    end

    it "quotes an added flag" do
      expect(words("flag_added", { flags: ["late"] })).to eq("Flag added: late")
    end

    it "counts and quotes the removed flags" do
      expect(words("flag_removed", { flags: ["late"] })).to eq("1 flag removed: late")
      expect(words("flag_removed", { flags: %w[keys tools] })).to eq("2 flags removed: keys; tools")
      expect(words("flag_removed", { flags: [] })).to eq("Flag removed (it had no text)")
    end
  end

  describe "the table" do
    it "refuses an action outside the list, in the database too" do
      expect { member.record_change!(:renamed, admin) }.to raise_error(ActiveRecord::RecordInvalid)
      expect do
        described_class.connection.execute(
          "INSERT INTO admin_changes (subject_id, action, occurred_at) VALUES (#{member.id}, 'renamed', now())"
        )
      end.to raise_error(ActiveRecord::StatementInvalid, /admin_changes_action_check/)
    end

    it "lists the same actions as the database check" do
      check = described_class.connection.select_value(
        "SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = 'admin_changes_action_check'"
      )
      expect(check.scan(/'([a-z_]+)'/).flatten).to match_array(described_class::ACTIONS)
    end

    it "keeps the history of a deleted account and reads it" do
      member.record_change!(:account_locked, admin)
      User.delete_account!(member, by: admin)
      expect(member.admin_changes.newest_first.map(&:action)).to eq(%w[account_deleted account_locked])
      expect(member.admin_changes.newest_first.last.subject).to eq(User.unscoped.find(member.id))
    end

    it "cannot be changed or destroyed once saved" do
      change = member.record_change!(:account_locked, admin)
      expect { change.update!(action: "account_unlocked") }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect { change.destroy }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect(described_class.sole.action).to eq("account_locked")
    end

    it "records the time of the change" do
      member.record_change!(:account_locked, nil)
      expect(described_class.sole.occurred_at).to eq(now)
    end
  end

  describe "role changes",
    mutant_expression: ["AdminChange", "User#change_role!", "User.change_roles!", "User.change_roles_and_spaces!",
                        "User.promote_and_add_spaces!"] do
    it "records one row per user whose role changed, with the old and new role" do
      staff = create(:user, :staff)
      User.change_roles!([member.id, staff.id], "staff", by: admin)
      expect(rows).to eq([row(member, "role_changed", from: "regular_user", to: "staff")])
    end

    it "records nothing for a user who already has the role, so a repeated change records once" do
      2.times { User.change_roles!([member.id], "volunteer", by: admin) }
      expect(rows).to eq([row(member, "role_changed", from: "regular_user", to: "volunteer")])
    end

    it "records nothing when the last-admin guard refuses" do
      expect { User.change_roles!([admin.id], "staff", by: admin) }.to raise_error(User::LastAdminError)
      expect(rows).to be_empty
    end

    it "records nothing when the spaces saved with the roles are refused" do
      staff = create(:user, :staff)
      expect do
        missing = Space.maximum(:id).to_i + 1000
        User.change_roles_and_spaces!([member.id], "staff", { staff.id => [missing] }, by: admin)
      end.to raise_error(User::SpacesNotAssignedError)
      expect(rows).to be_empty
    end

    it "records a promotion to staff with the spaces added" do
      space = create(:space)
      User.promote_and_add_spaces!([member.username], [space.id], by: admin)
      expect(rows).to eq([row(member, "role_changed", from: "regular_user", to: "staff"),
                          row(member, "spaces_changed", added: held(space), removed: [])])
    end

    it "records a change without an actor as made by the system" do
      member.change_role!("volunteer")
      expect(rows).to eq([row(member, "role_changed", actor: nil, from: "regular_user", to: "volunteer")])
    end
  end

  describe "space assignments" do
    let(:staff) { create(:user, :staff) }
    let(:kept) { create(:space) }
    let(:dropped) { create(:space) }
    let(:added) { create(:space) }

    before { [kept, dropped].each { |space| StaffSpace.create!(user: staff, space: space) } }

    it "records the spaces added and removed, once, and nothing when the same spaces are set again",
       mutant_expression: ["AdminChange", "User.assign_spaces_to!"] do
      2.times { User.assign_spaces_to!({ staff.id => [kept.id, added.id] }, by: admin) }
      expect(rows).to eq([row(staff, "spaces_changed", added: held(added), removed: held(dropped))])
    end

    it "records nothing when a chosen space does not exist" do
      expect { staff.assign_spaces!([kept.id, 0], by: admin) }.to raise_error(User::SpacesNotAssignedError)
      expect(rows).to be_empty
    end

    it "records only what add_spaces! added", mutant_expression: ["AdminChange", "User#add_spaces!"] do
      staff.add_spaces!([kept.id, added.id], by: admin)
      expect(rows).to eq([row(staff, "spaces_changed", added: held(added), removed: [])])
    end
  end

  describe "deactivation", mutant_expression: ["AdminChange", "User#deactivate!", "User#reactivate!"] do
    it "records a deactivation and a reactivation, and nothing for a repeated one" do
      2.times { member.deactivate!(by: admin) }
      2.times { member.reactivate!(by: admin) }
      expect(rows).to eq([row(member, "account_deactivated"), row(member, "account_reactivated")])
    end

    it "records nothing when the last-admin guard refuses" do
      expect { admin.deactivate!(by: admin) }.to raise_error(User::LastAdminError)
      expect(rows).to be_empty
    end
  end

  describe "admin lock", mutant_expression: ["AdminChange", "User#admin_lock!", "User#admin_unlock!"] do
    it "records a lock and an unlock, and nothing for a repeated one" do
      2.times { member.admin_lock!(by: admin) }
      2.times { member.admin_unlock!(by: admin) }
      expect(rows).to eq([row(member, "account_locked"), row(member, "account_unlocked")])
    end

    it "reads whether the account was locked from the database, not from a stale copy" do
      stale = User.find(member.id)
      member.admin_lock!(by: admin)
      stale.admin_lock!(by: admin)
      expect(rows).to eq([row(member, "account_locked")])
    end

    it "records an admin lock over a failed-login lockout, and the unlock of a failed-login lockout" do
      member.update!(locked: true, locked_until: 5.minutes.from_now)
      member.admin_lock!(by: admin)
      other = create(:user, :regular_user)
      other.update!(locked: true, locked_until: 5.minutes.from_now)
      other.admin_unlock!(by: admin)
      expect(rows).to eq([row(member, "account_locked"), row(other, "account_unlocked")])
    end

    it "records nothing when the lock fails" do
      User.where(id: member.id).delete_all
      expect { member.admin_lock!(by: admin) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(rows).to be_empty
    end
  end

  describe "account deletion",
    mutant_expression: ["AdminChange", "User.delete_account!", "User.restore_account!"] do
    it "records a deletion and a restore, and nothing for a repeated restore" do
      User.delete_account!(member, by: admin)
      2.times { User.restore_account!(User.unscoped.find(member.id), by: admin) }
      expect(rows).to eq([row(member, "account_deleted"), row(member, "account_restored")])
    end

    it "records nothing when the deletion is refused" do
      expect { User.delete_account!(admin, by: admin) }.to raise_error(User::LastAdminError)
      expect(rows).to be_empty
    end
  end

  describe "booking access" do
    let(:member) { create(:user, :regular_user, booking_approval: false) }

    def access_request(status = "pending")
      UserBookingApproval.create!(user: member, identity: "Other", comments: "c", date: now.to_date, status: status,
                                  staff: (admin if status == "approved"))
    end

    it "records an approval, and nothing when the member already has access" do
      request = access_request
      2.times { member.approve_booking_access(by: admin, request_id: request.id) }
      expect(rows).to eq([row(member, "booking_access_approved", request_id: request.id)])
    end

    it "records a decline of a pending request, and nothing when the same request is declined again" do
      request = access_request
      member.deny_booking_access(request, by: admin)
      member.deny_booking_access(request, by: admin) # the same instant: the request is saved unchanged
      travel 1.minute
      expect { member.deny_booking_access(request, by: admin) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(rows).to eq([row(member, "booking_access_declined", request_id: request.id)])
    end

    it "records a revoke of an approved request" do
      member.update!(booking_approval: true)
      request = access_request("approved")
      member.deny_booking_access(request, by: admin, reason: "Left")
      expect(rows).to eq([row(member, "booking_access_revoked", request_id: request.id)])
    end
  end

  describe "memberships" do
    before { create(:membership_tier, title_en: "Custom Membership", duration: 1) }

    it "records a custom grant, and nothing for the same grant repeated" do
      granted = Membership.grant_custom!(member, 10, by: admin)
      expect { Membership.grant_custom!(member, 10, by: admin) }.to raise_error(Membership::DuplicateGrant)
      expect(rows).to eq([row(member, "membership_granted", membership_id: granted.id, days: 10)])
    end

    it "records a revoke, and nothing for a membership that cannot be revoked" do
      granted = Membership.grant_custom!(member, 10, by: admin)
      AdminChange.delete_all
      granted.revoke!(by: admin)
      expect { granted.revoke!(by: admin) }.to raise_error(Membership::NotRevocable)
      expect(rows).to eq([row(member, "membership_revoked", membership_id: granted.id)])
    end
  end

  describe "certifications", mutant_expression: ["AdminChange", "Certification#update_standing!"] do
    let(:certification) { create(:certification) }

    it "records a demotion and a restore, and nothing for a change of the reason alone" do
      certification.update_standing!({ active: false, demotion_reason: "Unsafe" }, by: admin)
      certification.update_standing!({ active: false, demotion_reason: "Still unsafe" }, by: admin)
      certification.update_standing!({ active: true }, by: admin)
      expect(rows).to eq([row(certification.user, "certification_demoted", certification_id: certification.id),
                          row(certification.user, "certification_restored", certification_id: certification.id)])
    end

    it "records nothing when the user's flag cannot be written" do
      [certification, admin] # created before the writes of users are refused
      allow_any_instance_of(User).to receive(:save!).and_raise(ActiveRecord::StatementInvalid)
      expect { certification.update_standing!({ active: false }, by: admin) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(rows).to be_empty
    end
  end

  describe "#description" do
    it "names the roles, and says when there was none" do
      change = member.record_change!(:role_changed, admin, from: nil, to: "staff")
      expect(change.description).to eq("Role changed from no role to staff")
    end

    it "names the spaces as they were named when the change was made, without reading the spaces again" do
      space = create(:space, name: "Makerspace")
      staff = create(:user, :staff)
      staff.add_spaces!([space.id], by: admin)
      space.update!(name: "Renamed")
      change = staff.admin_changes.sole
      expect(count_queries { change.description }).to eq(0)
      expect(change.description).to eq("Spaces added: Makerspace; removed: none")
    end

    it "gives the ids of the other changes" do
      change = member.record_change!(:membership_granted, admin, membership_id: 7, days: 3)
      expect(change.description).to eq("Custom membership #7 of 3 days granted")
    end
  end

  describe "filters" do
    it "filter by action and actor, and a blank filter keeps everything" do
      admin.update!(name: "Zoe Admin")
      other = create(:user, :admin, name: "alice Admin")
      locked = member.record_change!(:account_locked, admin)
      unlocked = member.record_change!(:account_unlocked, other)
      expect(described_class.with_action("account_locked")).to eq([locked])
      expect(described_class.by_actor(other.id)).to eq([unlocked])
      expect(described_class.with_action("").by_actor(nil)).to contain_exactly(locked, unlocked)
      expect(described_class.actor_users).to eq([other, admin])
    end
  end
end
