# frozen_string_literal: true

require "rails_helper"

# Who may remove a member's flags, and what the change history records when flags are added and removed.
RSpec.describe Flaggable, type: :model do
  let(:staff) { create(:user, :staff) }
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }

  def rows = AdminChange.order(:id).map { |row| [row.subject_id, row.actor_id, row.action, row.details["flags"]] }

  describe "#flags_removable_by?" do
    it "lets staff and admins remove the flags of another account" do
      expect([staff, admin].map { |actor| member.flags_removable_by?(actor) }).to eq([true, true])
    end

    it "lets nobody remove the flags of their own account, an admin included" do
      expect([member, staff, admin].map { |own| own.flags_removable_by?(User.find(own.id)) }).to all(be(false))
    end

    it "lets no member or volunteer, and nobody without an account, remove flags" do
      actors = [create(:user, :regular_user), create(:user, :volunteer), User.new, build(:user, :staff)]

      expect(actors.map { |actor| member.flags_removable_by?(actor) }).to all(be(false))
    end

    it "still lets other staff remove the flags of a deleted account" do
      User.delete_account!(member, by: admin)

      expect(User.including_deleted.find(member.id).flags_removable_by?(staff)).to be(true)
    end
  end

  describe "the change history" do
    it "records an added flag with its text and who added it" do
      member.add_flag("late", by: staff)

      expect(rows).to eq([[member.id, staff.id, "flag_added", ["late"]]])
    end

    it "records a flag added to one's own account" do
      staff.add_flag("late", by: staff)

      expect(rows).to eq([[staff.id, staff.id, "flag_added", ["late"]]])
    end

    it "records a flag once, however often it is added" do
      2.times { member.add_flag("late", by: staff) }

      expect(rows.size).to eq(1)
    end

    it "records a listed text that flags the member again" do
      member.update_columns(flagged: false, flag_message: "; late")
      member.add_flag("late", by: staff)

      expect(rows).to eq([[member.id, staff.id, "flag_added", ["late"]]])
    end

    it "records a removed flag once, and nothing for a text that is not listed" do
      member.update_columns(flagged: true, flag_message: "; late; keys")
      ["late", "late", "unknown", nil].each { |text| member.remove_flag(text, by: admin) }

      expect(rows).to eq([[member.id, admin.id, "flag_removed", ["late"]]])
    end

    it "records the clearing of all flags as one row that names them all" do
      member.update_columns(flagged: true, flag_message: "Owes a key; late; tools")
      2.times { member.clear_flags(by: staff) }

      expect(rows).to eq([[member.id, staff.id, "flag_removed", ["Owes a key", "late", "tools"]]])
    end

    it "records the clearing of a flag that has no text" do
      member.update_columns(flagged: true, flag_message: nil)
      member.clear_flags(by: staff)

      expect(rows).to eq([[member.id, staff.id, "flag_removed", []]])
    end

    it "records nothing when there is no flag to clear" do
      [[nil, nil], [false, ""], [false, nil]].each do |flagged, message|
        member.update_columns(flagged: flagged, flag_message: message)
        member.clear_flags(by: staff)
      end

      expect(rows).to eq([])
    end

    it "keeps the flags as they were when the history row cannot be written" do
      member.update_columns(flagged: true, flag_message: "; late")
      nobody = User.instantiate("id" => -1)

      expect { member.clear_flags(by: nobody) }.to raise_error(ActiveRecord::InvalidForeignKey)
      expect(member.reload).to have_attributes(flagged: true, flag_message: "; late")
    end

    it "does not record a demotion a second time as a flag" do
      certification = create(:certification, user: member)
      certification.update_standing!({ active: false, demotion_reason: "Unsafe" }, by: admin)

      expect(AdminChange.pluck(:action)).to eq(["certification_demoted"])
    end
  end
end
