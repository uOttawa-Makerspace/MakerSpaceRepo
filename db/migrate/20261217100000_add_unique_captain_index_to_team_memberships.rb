require Rails.root.join("lib/unique_index_guard")

# A team has at most one captain, enforced by the database. The model-level uniqueness check cannot stop two
# concurrent requests from each making a different member captain. The index covers only captain rows (role 2),
# so any number of other members is allowed.
#
# If a team already has several captains the migration stops and names those teams and rows; it never changes
# or removes a membership (which captain stays is a decision for a person).
class AddUniqueCaptainIndexToTeamMemberships < ActiveRecord::Migration[8.1]
  include UniqueIndexGuard
  disable_ddl_transaction!

  INDEX_NAME = "index_team_memberships_on_team_id_captain".freeze
  CAPTAIN_ROLE = 2

  def up
    add_unique_index_concurrently :team_memberships, :team_id,
                                  name: INDEX_NAME, where: "role = #{CAPTAIN_ROLE}",
                                  remedy: "Give all but one captain of each team another role, " \
                                          "then run the migration again"
  end

  def down
    remove_unique_index_concurrently :team_memberships, name: INDEX_NAME
  end
end
