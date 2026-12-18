# frozen_string_literal: true

require "rails_helper"

RSpec.describe Team, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  it { should have_many(:team_memberships).dependent(:destroy) }
  it { should have_many(:members).through(:team_memberships) }

  it "requires a name with a custom message" do
    team = Team.new(name: "")
    expect(team).not_to be_valid
    expect(team.errors[:name]).to eq(["A team name is required."])
  end

  it "allows duplicate team names" do
    Team.create!(name: "Same")
    expect(Team.new(name: "Same")).to be_valid
  end

  describe "#captain_options", mutant_expression: "Team#captain_options" do
    let(:team) { Team.create!(name: "Alpha") }

    def join(user, role) = TeamMembership.create!(team: team, user: user, role: role)

    it "puts the captain first, then the other members by name ignoring case, each once" do
      zed = create(:user, :regular_user, name: "Zed", username: "zedu")
      amy = create(:user, :regular_user, name: "amy", username: "amyu")
      boss = create(:user, :regular_user, name: "Zzz Boss", username: "boss")
      join(zed, :lead)
      join(amy, :regular_member)
      join(boss, :captain)

      expect(team.captain_options).to eq([["Zzz Boss (boss)", boss.id], ["amy (amyu)", amy.id], ["Zed (zedu)", zed.id]])
    end

    it "lists the members when the team has no captain" do
      amy = create(:user, :regular_user, name: "amy", username: "amyu")
      join(amy, :lead)

      expect(team.captain_options).to eq([["amy (amyu)", amy.id]])
    end

    it "is empty for a team with no members" do
      expect(team.captain_options).to eq([])
    end
  end

  describe "#captain" do
    let(:team) { Team.create!(name: "T") }

    it "is nil without a captain membership" do
      TeamMembership.create!(team: team, user: create(:user), role: :lead)
      expect(team.captain).to be_nil
    end

    it "returns the captain's user" do
      user = create(:user)
      TeamMembership.create!(team: team, user: user, role: :captain)
      expect(team.captain).to eq(user)
    end

    it "is nil when the captain's account is soft-deleted, though the membership remains" do
      user = create(:user)
      TeamMembership.create!(team: team, user: user, role: :captain)
      user.update_columns(deleted: true)

      expect(team.captain).to be_nil
      expect(team.team_memberships.role_captain.count).to eq(1)
    end

    it "ignores the captains of other teams" do
      TeamMembership.create!(team: Team.create!(name: "Other"), user: create(:user), role: :captain)
      expect(team.captain).to be_nil
    end

    it "runs one query for a captain, a missing captain and a soft-deleted captain" do
      user = create(:user)
      TeamMembership.create!(team: team, user: user, role: :captain)
      expect(count_queries { team.captain }).to eq(1)

      user.update_columns(deleted: true)
      expect(count_queries { team.captain }).to eq(1)

      TeamMembership.where(team: team).delete_all
      expect(count_queries { team.captain }).to eq(1)
    end

    it "gives the same captain without a query when the memberships are loaded with their users" do
      user = create(:user)
      TeamMembership.create!(team: team, user: create(:user), role: :lead)
      TeamMembership.create!(team: team, user: user, role: :captain)
      TeamMembership.create!(team: team, user: create(:user), role: :regular_member)
      loaded = Team.includes(team_memberships: :user).find(team.id)

      expect(count_queries { loaded.captain }).to eq(0)
      expect(loaded.captain).to eq(user)

      user.update_columns(deleted: true)
      expect(Team.includes(team_memberships: :user).find(team.id).captain).to be_nil
    end

    it "is nil without a query when the loaded memberships have no captain" do
      TeamMembership.create!(team: team, user: create(:user), role: :lead)
      loaded = Team.includes(team_memberships: :user).find(team.id)

      expect(count_queries { loaded.captain }).to eq(0)
      expect(loaded.captain).to be_nil
    end
  end

  describe "#member_count" do
    let(:team) { Team.create!(name: "T") }

    before do
      TeamMembership.create!(team: team, user: create(:user), role: :captain)
      TeamMembership.create!(team: team, user: create(:user), role: :lead)
      gone = create(:user)
      TeamMembership.create!(team: team, user: gone, role: :regular_member)
      gone.update_columns(deleted: true)
    end

    it "counts members whose accounts are not soft-deleted" do
      expect(team.member_count).to eq(2)
    end

    it "counts in one query when the memberships are not loaded" do
      expect(count_queries { team.member_count }).to eq(1)
    end

    it "gives the same count without a query when the memberships are loaded with their users" do
      loaded = Team.includes(team_memberships: :user).find(team.id)

      expect(count_queries { loaded.member_count }).to eq(0)
      expect(loaded.member_count).to eq(2)
    end
  end

  describe "#update_with_captain!" do
    let(:team) { Team.create!(name: "T") }
    let!(:old_captain) { TeamMembership.create!(team: team, user: create(:user), role: :captain) }
    let!(:member) { TeamMembership.create!(team: team, user: create(:user)) }

    it "renames the team and swaps the captain together" do
      team.update_with_captain!({ name: "Renamed" }, member)
      expect(team.reload.name).to eq("Renamed")
      expect([old_captain.reload.role, member.reload.role]).to eq(%w[lead captain])
    end

    # Another request made someone else captain after this one read the team (stale read), and the uniqueness
    # check is skipped on this membership, so the index is what refuses the second captain. Both are stubbed to
    # stage that race.
    it "changes nothing when the database refuses the new captain" do
      other = create(:user)
      allow(team.team_memberships).to receive(:role_captain).and_return(TeamMembership.none)
      allow(member).to receive(:valid?).and_return(true)
      old_captain.update!(role: :lead)
      TeamMembership.create!(team: team, user: other, role: :captain)

      expect { team.update_with_captain!({ name: "Renamed" }, member) }
        .to raise_error(ActiveRecord::RecordInvalid, /Role has already been taken/)
      expect(team.reload.name).to eq("T")
      expect(member.reload.role).to eq("regular_member")
      expect(team.team_memberships.role_captain.pluck(:user_id)).to eq([other.id])
    end
  end

  describe "#change_captain!" do
    let(:team) { Team.create!(name: "T") }
    let!(:old_captain) { TeamMembership.create!(team: team, user: create(:user), role: :captain) }
    let!(:member) { TeamMembership.create!(team: team, user: create(:user)) }

    it "makes the current captain a lead and the given member the captain" do
      team.change_captain!(member)
      expect([old_captain.reload.role, member.reload.role]).to eq(%w[lead captain])
    end

    it "leaves the other members and the other teams' captains as they were" do
      lead = TeamMembership.create!(team: team, user: create(:user), role: :lead)
      other_team = Team.create!(name: "U")
      other_captain = TeamMembership.create!(team: other_team, user: create(:user), role: :captain)
      team.change_captain!(member)
      expect([lead.reload.role, other_captain.reload.role]).to eq(%w[lead captain])
    end

    it "writes nothing when the given member already is the captain" do
      before = old_captain.reload.updated_at
      travel_to(1.hour.from_now) { team.change_captain!(old_captain) }
      expect(old_captain.reload).to have_attributes(role: "captain", updated_at: before)
    end

    it "makes the member captain of a team that has none" do
      old_captain.update!(role: :lead)
      team.change_captain!(member)
      expect([old_captain.reload.role, member.reload.role]).to eq(%w[lead captain])
    end

    it "finds the captain among members who joined before the captain did" do
      other_team = Team.create!(name: "V")
      early_lead = TeamMembership.create!(team: other_team, user: create(:user), role: :lead)
      late_captain = TeamMembership.create!(team: other_team, user: create(:user), role: :captain)
      newcomer = TeamMembership.create!(team: other_team, user: create(:user))
      other_team.change_captain!(newcomer)
      expect([early_lead, late_captain, newcomer].map { |m| m.reload.role }).to eq(%w[lead lead captain])
    end

    # Another request made someone else captain after this one read the team (stale read), and the uniqueness
    # check is skipped on this membership, so the index is what refuses the second captain.
    it "reports the database's refusal of a second captain as a validation error and changes nothing" do
      other = create(:user)
      allow(team.team_memberships).to receive(:role_captain).and_return(TeamMembership.none)
      allow(member).to receive(:valid?).and_return(true)
      old_captain.update!(role: :lead)
      TeamMembership.create!(team: team, user: other, role: :captain)

      expect { team.change_captain!(member) }
        .to raise_error(ActiveRecord::RecordInvalid, /Role has already been taken/)
      expect(member.reload.role).to eq("regular_member")
    end

    it "keeps the current captain when the new one cannot be saved" do
      allow(member).to receive(:update!).and_raise(ActiveRecord::StatementInvalid)
      expect { team.change_captain!(member) }.to raise_error(ActiveRecord::StatementInvalid)
      expect([old_captain.reload.role, member.reload.role]).to eq(%w[captain regular_member])
    end
  end

  it "destroys memberships with the team" do
    team = Team.create!(name: "T")
    TeamMembership.create!(team: team, user: create(:user))
    expect { team.destroy }.to change(TeamMembership, :count).by(-1)
  end
end
