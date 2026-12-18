class Team < ApplicationRecord
  has_many :team_memberships, dependent: :destroy
  has_many :members, through: :team_memberships, source: :user

  validates :name, presence: true

  # Creates the team and its captain's membership together, or neither.
  def self.create_with_captain!(attributes, captain)
    transaction do
      create!(attributes).tap { |team| TeamMembership.create!(team: team, user: captain, role: :captain) }
    end
  end

  # Renames the team and hands the captaincy to the given membership together, or neither.
  def update_with_captain!(attributes, new_captain_membership)
    transaction do
      update!(attributes)
      change_captain!(new_captain_membership)
    end
  end

  # The current captain becomes a lead and the given membership becomes captain.
  def change_captain!(new_captain_membership)
    current = team_memberships.role_captain.first
    return if current == new_captain_membership

    transaction do
      current&.update!(role: :lead)
      new_captain_membership.refusing_second_captain { new_captain_membership.update!(role: :captain) }
    end
  end

  def captain
    captains = team_memberships.where(role: :captain)

    captains.empty? ? nil : team_memberships.where(role: :captain).first.user
  end
end
