# frozen_string_literal: true

require "rails_helper"

# The admin actions on a member's account whose history is kept (AdminChange): how each behaves.
RSpec.describe User, "admin actions on an account", type: :model do
  let(:admin) { create(:user, :admin) }

  def logged_lines
    lines = []
    allow(Rails.logger).to receive(:info).and_call_original
    allow(Rails.logger).to receive(:info).with(/\[ROLE_CHANGE\]/) { |line| lines << line }
    yield
    lines
  end

  describe ".change_roles!", mutant_expression: ["User", "User.change_roles!", "User.guarding_last_admin!"] do
    it "logs one [ROLE_CHANGE] line per user changed, naming the old role, the new one and the admin" do
      member = create(:user, :regular_user)
      lines = logged_lines { described_class.change_roles!([member.id], "staff", by: admin) }
      expect(lines).to eq(
        ["[ROLE_CHANGE] User##{member.id} role changed from 'regular_user' to 'staff' by Admin##{admin.id}"]
      )
      expect(member.reload.role).to eq("staff")
    end

    it "logs a user whose role stays the same too, and leaves the admin blank without an actor" do
      staff = create(:user, :staff)
      lines = logged_lines { described_class.change_roles!([staff.id], "staff") }
      expect(lines).to eq(["[ROLE_CHANGE] User##{staff.id} role changed from 'staff' to 'staff' by Admin#"])
    end

    it "logs nothing when the last-admin guard refuses the change" do
      lines = logged_lines do
        expect { described_class.change_roles!([admin.id], "staff", by: admin) }.to raise_error(User::LastAdminError)
      end
      expect(lines).to be_empty
      expect(admin.reload.role).to eq("admin")
    end
  end

  describe ".promote_to_staff!", mutant_expression: ["User", "User.promote_to_staff!"] do
    it "logs the users it promotes only" do
      member = create(:user, :regular_user)
      staff = create(:user, :staff)
      lines = logged_lines { described_class.promote_to_staff!([member.id, staff.id, admin.id], by: admin) }
      expect(lines).to eq(
        ["[ROLE_CHANGE] User##{member.id} role changed from 'regular_user' to 'staff' by Admin##{admin.id}"]
      )
    end
  end

  describe ".change_roles_and_spaces!", mutant_expression: ["User", "User.change_roles_and_spaces!"] do
    it "changes the roles and the spaces together" do
      staff = create(:user, :staff)
      member = create(:user, :regular_user)
      space = create(:space)
      described_class.change_roles_and_spaces!([member.id], "volunteer", { staff.id.to_s => [space.id.to_s] },
                                               by: admin)
      expect(member.reload.role).to eq("volunteer")
      expect(staff.staff_spaces.pluck(:space_id)).to eq([space.id])
    end

    it "keeps every role when a chosen space does not exist" do
      staff = create(:user, :staff)
      member = create(:user, :regular_user)
      expect do
        described_class.change_roles_and_spaces!([member.id], "staff", { staff.id => [Space.maximum(:id).to_i + 1000] },
                                                 by: admin)
      end.to raise_error(User::SpacesNotAssignedError)
      expect(member.reload.role).to eq("regular_user")
    end
  end

  describe ".restore_account!", mutant_expression: ["User", "User.restore_account!"] do
    it "restores a deleted account and answers true" do
      member = create(:user, :regular_user)
      described_class.delete_account!(member, by: admin)
      expect(described_class.restore_account!(described_class.unscoped.find(member.id))).to be(true)
      expect(member.reload.deleted).to be(false)
    end

    it "answers false and changes nothing for an account that is not deleted" do
      member = create(:user, :regular_user)
      expect { expect(described_class.restore_account!(member)).to be(false) }
        .not_to(change { member.reload.updated_at })
    end
  end

  describe "#update_standing! on a certification" do
    let(:certification) { create(:certification) }

    it "demotes, recording who did it and why, and flags the user",
       mutant_expression: ["User", "Certification#update_standing!"] do
      certification.update_standing!({ active: false, demotion_reason: "Unsafe" }, by: admin)
      expect(Certification.unscoped.find(certification.id))
        .to have_attributes(active: false, demotion_staff_id: admin.id, demotion_reason: "Unsafe")
      expect(certification.user.reload.flagged).to be(true)
    end

    it "restores a demoted certification and clears the flag it set" do
      certification.update_standing!({ active: false, demotion_reason: "Unsafe" }, by: admin)
      certification.update_standing!({ active: true }, by: admin)
      expect(Certification.find(certification.id).active).to be(true)
      expect(certification.user.reload.flagged).to be(false)
    end
  end
end
