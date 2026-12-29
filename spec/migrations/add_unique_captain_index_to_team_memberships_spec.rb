# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261217100000_add_unique_captain_index_to_team_memberships")

# CREATE INDEX CONCURRENTLY cannot run in a transaction, so this spec runs outside the transactional wrapper.
# It drops the index to build teams with two captains, then restores it and removes its rows.
RSpec.describe AddUniqueCaptainIndexToTeamMemberships do
  self.use_transactional_tests = false

  let(:conn) { ActiveRecord::Base.connection }
  let(:index) { described_class::INDEX_NAME }
  let!(:team) { Team.create!(name: "Doubled") }
  let!(:clean_team) { Team.create!(name: "Clean") }
  let!(:users) { create_list(:user, 4) }

  before { conn.execute("DROP INDEX IF EXISTS #{index}") }

  after do
    team_ids = [team.id, clean_team.id]
    TeamMembership.where(team_id: team_ids).delete_all
    Team.where(id: team_ids).delete_all
    User.unscoped.where(id: users.map(&:id)).delete_all
    migrate(:up) unless found
  end

  def found = conn.indexes(:team_memberships).find { |i| i.name == index }

  def migrate(direction = :up)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
    PooledStatements.reset
  end

  def insert(team, user, role)
    TeamMembership.new(team_id: team.id, user_id: user.id, role: role).tap { |tm| tm.save!(validate: false) }.id
  end

  it "stops naming the team and its captain rows when a team has two captains, and changes nothing" do
    ids = [insert(team, users[0], :captain), insert(team, users[1], :captain)]
    insert(clean_team, users[2], :captain)

    expect { migrate }.to raise_error(UniqueIndexGuard::DuplicatesFound, /team_id=#{team.id} -> ids #{ids.join(',')}/)
    expect(found).to be_nil
    expect(TeamMembership.where(team_id: team.id).pluck(:id, :role)).to eq(ids.map { |id| [id, "captain"] })
  end

  it "builds a valid partial unique index over captains only and removes it on down" do
    insert(team, users[0], :captain)
    insert(team, users[1], :lead)
    insert(team, users[2], :regular_member)

    migrate

    expect(found).to have_attributes(unique: true, columns: ["team_id"], where: "(role = 2)")
    expect(found).to be_valid
    expect { insert(team, users[3], :captain) }.to raise_error(ActiveRecord::RecordNotUnique)
    expect { insert(clean_team, users[3], :captain) }.not_to raise_error

    migrate(:down)
    expect(found).to be_nil
    expect(TeamMembership.where(team_id: team.id).count).to eq(3)
  end
end
