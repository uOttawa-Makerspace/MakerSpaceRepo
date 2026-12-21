# frozen_string_literal: true

require "rails_helper"

# Shared by the legacy controllers and /api/v1/users.
RSpec.describe User do
  describe ".change_roles!" do
    it "changes all roles in one go and is all-or-nothing on the last-admin guard" do
      only_admin = create(:user, :admin)
      other = create(:user)
      expect { User.change_roles!([only_admin.id, other.id], "staff") }.to raise_error(User::LastAdminError)
      expect(only_admin.reload.role).to eq("admin")
      expect(other.reload.role).to eq("regular_user")
    end

    it "allows promoting to admin and demoting when another usable admin remains" do
      a = create(:user, :admin)
      create(:user, :admin)
      User.change_roles!([a.id], "regular_user")
      expect(a.reload.role).to eq("regular_user")
    end

    it "rejects an unknown role" do
      u = create(:user)
      expect { User.change_roles!([u.id], "root") }.to raise_error(ArgumentError)
    end
  end

  describe "#change_role! cable disconnect" do
    let(:calls) { [] }

    before do
      allow(ActionCable.server.remote_connections).to receive(:where) do |current_user:|
        double("remote").tap { |remote| allow(remote).to receive(:disconnect) { calls << current_user.id } }
      end
    end

    it "closes the connections of a staff member or admin demoted below staff, once" do
      staff = create(:user, :staff)
      staff.change_role!("regular_user")
      expect(calls).to eq([staff.id])
    end

    it "does not close them on a promotion or a change between staff and admin" do
      user = create(:user, :regular_user)
      %w[staff admin staff].each { |role| user.change_role!(role) }
      expect(calls).to be_empty
    end

    it "closes them after the outer transaction commits, and not when it rolls back" do
      kept = create(:user, :staff)
      undone = create(:user, :staff)
      User.transaction do
        kept.change_role!("regular_user")
        expect(calls).to be_empty
      end
      expect(calls).to eq([kept.id])
      User.transaction do
        undone.change_role!("regular_user")
        raise ActiveRecord::Rollback
      end
      expect(calls).to eq([kept.id])
    end
  end

  describe "#sync_programs!" do
    let(:user) { create(:user) }

    it "joins, leaves and keeps (nil) memberships" do
      user.programs.create!(program_type: Program::TEAMS)
      expect(user.sync_programs!(development: true, volunteer: true)).to match_array([Program::DEV_PROGRAM, Program::VOLUNTEER, Program::TEAMS])
      expect(user.sync_programs!(development: false, volunteer: true, teams: false)).to eq([Program::VOLUNTEER])
    end
  end

  describe "#sync_programs! with memberships left as they are", mutant_expression: "User#sync_programs!" do
    let(:user) { create(:user) }

    it "applies the later memberships when an earlier one is nil" do
      expect(user.sync_programs!(development: nil, volunteer: true, teams: true))
        .to match_array([Program::VOLUNTEER, Program::TEAMS])
    end

    it "keeps a nil membership as it is while the others change" do
      user.programs.create!(program_type: Program::DEV_PROGRAM)
      user.programs.create!(program_type: Program::TEAMS)

      expect(user.sync_programs!(development: nil, volunteer: true, teams: nil))
        .to match_array([Program::DEV_PROGRAM, Program::VOLUNTEER, Program::TEAMS])
    end

    it "answers with the memberships as stored even when the user's programs were loaded before" do
      user.programs.load

      expect(user.sync_programs!(development: true, volunteer: nil)).to eq([Program::DEV_PROGRAM])
    end

    it "leaves a program the user is not in without error" do
      user.programs.create!(program_type: Program::DEV_PROGRAM)

      expect(user.sync_programs!(development: true, volunteer: false)).to eq([Program::DEV_PROGRAM])
    end

    it "removes only the programs asked to leave" do
      [Program::DEV_PROGRAM, Program::VOLUNTEER, Program::TEAMS].each { |type| user.programs.create!(program_type: type) }

      expect(user.sync_programs!(development: false, volunteer: true, teams: true))
        .to match_array([Program::VOLUNTEER, Program::TEAMS])
    end
  end

  describe ".promote_to_staff!" do
    it "promotes a regular user and leaves staff and admin roles alone" do
      regular = create(:user, :regular_user)
      admin = create(:user, :admin)
      staff = create(:user, :staff)
      User.promote_to_staff!([regular.id, admin.id, staff.id])
      expect([regular, admin, staff].map { |u| u.reload.role }).to eq(%w[staff admin staff])
    end

    it "promotes a user whose role is empty" do
      blank = create(:user, :regular_user)
      User.where(id: blank.id).update_all(role: nil)
      User.promote_to_staff!([blank.id])
      expect(blank.reload.role).to eq("staff")
    end

    it "leaves a user who became admin since they were loaded as an admin" do
      stale = create(:user, :regular_user)
      User.where(id: stale.id).update_all(role: "admin")
      expect { User.promote_to_staff!([stale.id]) }.not_to raise_error
      expect(stale.reload.role).to eq("admin")
    end
  end

  describe ".delete_account! actor check" do
    it "refuses when the actor was demoted after the actor was loaded" do
      actor = create(:user, :admin)
      create(:user, :admin)
      target = create(:user, :regular_user)
      stale_actor = User.find(actor.id)
      actor.update_column(:role, "regular_user")

      expect { User.delete_account!(target, actor: stale_actor) }.to raise_error(User::NotAdminError)
      expect(target.reload.deleted).to be(false)
    end

    it "refuses when there is no actor" do
      create(:user, :admin)
      target = create(:user, :regular_user)

      expect { User.delete_account!(target, actor: nil) }.to raise_error(User::NotAdminError)
      expect(target.reload.deleted).to be(false)
    end

    it "deletes when the actor is still an admin" do
      actor = create(:user, :admin)
      target = create(:user, :regular_user)

      expect(User.delete_account!(target, actor: actor)).to be(true)
    end

    it "removes the deleted user's uOEng record and no other user's" do
      actor = create(:user, :admin)
      target = create(:user, :regular_user)
      other = create(:user, :regular_user)
      [target, other].each { |u| UoengProfile.create!(user: u, source: "email", checked_at: Time.current) }

      User.delete_account!(target, actor: actor)

      expect(UoengProfile.where(user: target)).to be_empty
      expect(UoengProfile.where(user: other).count).to eq(1)
    end

    it "keeps the uOEng record when a later step of the deletion fails" do
      actor = create(:user, :admin)
      target = create(:user, :regular_user)
      UoengProfile.create!(user: target, source: "email", checked_at: Time.current)
      allow(target).to receive(:soft_delete!).and_raise(ActiveRecord::StatementInvalid, "write failed")

      expect { User.delete_account!(target, actor: actor) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(UoengProfile.where(user: target).count).to eq(1)
      expect(target.reload.deleted).to be(false)
    end

    it "keeps the uOEng record when the deletion is refused" do
      create(:user, :admin)
      target = create(:user, :regular_user)
      UoengProfile.create!(user: target, source: "email", checked_at: Time.current)

      expect { User.delete_account!(target, actor: nil) }.to raise_error(User::NotAdminError)
      expect(UoengProfile.where(user: target).count).to eq(1)
    end
  end

  describe "#sync_programs! atomicity" do
    it "rolls back the earlier changes when a later one fails" do
      user = create(:user)
      user.programs.create!(program_type: Program::VOLUNTEER)
      allow_any_instance_of(Program).to receive(:destroy).and_raise(ActiveRecord::StatementInvalid, "boom")
      # development is joined first, then leaving volunteer raises
      expect { user.sync_programs!(development: true, volunteer: false) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(user.programs.reload.pluck(:program_type)).to eq([Program::VOLUNTEER])
    end
  end

  describe "#sync_programs! failures that do not raise by themselves" do
    it "rolls back a join when the following leave is refused (destroy returns false)" do
      user = create(:user)
      user.programs.create!(program_type: Program::VOLUNTEER)
      allow_any_instance_of(Program).to receive(:destroy).and_return(false)
      expect { user.sync_programs!(development: true, volunteer: false) }.to raise_error(ActiveRecord::RecordNotDestroyed)
      expect(user.programs.reload.pluck(:program_type)).to eq([Program::VOLUNTEER])
    end

    it "rolls back an earlier leave when a later join fails" do
      user = create(:user)
      user.programs.create!(program_type: Program::DEV_PROGRAM)
      allow(Program).to receive(:join).and_raise(ActiveRecord::StatementInvalid, "boom")
      expect { user.sync_programs!(development: false, volunteer: true) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(user.programs.reload.pluck(:program_type)).to eq([Program::DEV_PROGRAM])
    end
  end

  describe ".text_search" do
    it "matches wildcard characters in the query literally" do
      u = create(:user, name: "Wild Card")
      pct = create(:user, name: "100% Real")
      expect(User.text_search("%")).to contain_exactly(pct)
      expect(User.text_search("_")).not_to include(u)
    end

    it "returns every user for a blank term and strips the term" do
      u = create(:user, name: "Zoé Findable")
      expect(User.text_search(nil)).to include(u)
      expect(User.text_search("  ")).to include(u)
      expect(User.text_search("  zoe findable  ")).to include(u)
    end

    it "matches name, email and username regardless of case and accents" do
      u = create(:user, name: "Zoé Findable", email: "findable.mail@example.test", username: "findableuser")
      other = create(:user, name: "Nobody Here", email: "nobody@example.test", username: "nobodyhere")
      %w[ZOE MAIL@EXAMPLE FINDABLEUSER].each do |term|
        expect(User.text_search(term)).to include(u)
        expect(User.text_search(term)).not_to include(other)
      end
    end
  end
end
