class TeamMembership < ApplicationRecord
  belongs_to :user, optional: true
  belongs_to :team, optional: true

  enum :role, %i[regular_member lead captain], prefix: true

  validates_uniqueness_of :user_id, scope: :team_id
  validates_uniqueness_of :role, scope: :team_id, if: :role_captain?

  # The unique index that lets a team have one captain.
  CAPTAIN_INDEX = "index_team_memberships_on_team_id_captain".freeze

  # Runs the write. When the database refuses a second captain (two requests passed the uniqueness check at the
  # same moment), it is reported as the same validation error the check gives.
  def refusing_second_captain
    yield
  rescue ActiveRecord::RecordNotUnique => e
    raise unless e.message.include?(CAPTAIN_INDEX)

    errors.add(:role, :taken)
    raise ActiveRecord::RecordInvalid, self
  end
end
