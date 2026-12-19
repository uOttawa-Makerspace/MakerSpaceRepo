# frozen_string_literal: true

require "rails_helper"

RSpec.describe TeamMembership, type: :model do
  let(:team) { Team.create!(name: "T") }
  let(:user) { create(:user) }

  it "has regular_member (default), lead and captain roles with prefixed predicates" do
    expect(TeamMembership.roles.keys).to eq(%w[regular_member lead captain])
    membership = TeamMembership.create!(team: team, user: user)
    expect(membership).to be_role_regular_member
    membership.update!(role: :lead)
    expect(membership).to be_role_lead
  end

  it "allows one membership per user per team" do
    TeamMembership.create!(team: team, user: user)
    dup = TeamMembership.new(team: team, user: user)
    expect(dup).not_to be_valid
    expect(TeamMembership.new(team: Team.create!(name: "U"), user: user)).to be_valid
  end

  it "allows only one captain per team" do
    TeamMembership.create!(team: team, user: user, role: :captain)
    second = TeamMembership.new(team: team, user: create(:user), role: :captain)
    expect(second).not_to be_valid
    expect(second.errors[:role]).to include("has already been taken")
    expect(TeamMembership.new(team: team, user: create(:user), role: :lead)).to be_valid
  end

  describe "the one-captain index" do
    let!(:captain) { TeamMembership.create!(team: team, user: user, role: :captain) }

    def insert_captain(team_id, user_id)
      TeamMembership.transaction(requires_new: true) do
        TeamMembership.new(team_id: team_id, user_id: user_id, role: :captain).save!(validate: false)
      end
    end

    it "refuses a second captain row for a team even when validations are skipped" do
      expect { insert_captain(team.id, create(:user).id) }.to raise_error(ActiveRecord::RecordNotUnique)
      expect(team.team_memberships.role_captain.count).to eq(1)
    end

    it "allows captains of different teams and any number of other members of one team" do
      expect { insert_captain(Team.create!(name: "U").id, create(:user).id) }.not_to raise_error
      2.times { TeamMembership.create!(team: team, user: create(:user), role: :lead) }
      expect(team.team_memberships.count).to eq(3)
    end

    it "reports the database refusal as the validation error of the uniqueness check" do
      second = TeamMembership.new(team: team, user: create(:user), role: :captain)
      expect { second.refusing_second_captain { insert_captain(team.id, second.user_id) } }
        .to raise_error(ActiveRecord::RecordInvalid, "Validation failed: Role has already been taken")
    end

    it "does not hide other uniqueness errors" do
      expect { captain.refusing_second_captain { raise ActiveRecord::RecordNotUnique, "index_other_index" } }
        .to raise_error(ActiveRecord::RecordNotUnique, "index_other_index")
    end
  end

  it "rejects an unknown role with ArgumentError" do
    expect { TeamMembership.new(role: "boss") }.to raise_error(ArgumentError)
  end

  it "does not require user or team (both optional)" do
    expect(TeamMembership.new).to be_valid
  end
end
