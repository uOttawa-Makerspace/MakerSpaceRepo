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

  # [label, user id] pairs for choosing a captain among the members: the captain first (if there is one),
  # then everyone else by name.
  def captain_options
    memberships = team_memberships.eager_load(:user).merge(User.by_name)
    captains, others = memberships.partition(&:role_captain?)
    (captains + others).map do |membership|
      user = membership.user
      ["#{user.name} (#{user.username})", user.id]
    end
  end

  # The captain's user, or nil without a captain (also when the captain's account is soft-deleted).
  # Reads the loaded memberships (with their users) when they are loaded, so a list of teams needs no query per team.
  def captain
    return team_memberships.find(&:role_captain?)&.user if team_memberships.loaded?

    User.joins(:team_memberships).merge(team_memberships.role_captain).first
  end

  # How many members have an account that is not soft-deleted, the same as members.count.
  # Reads the loaded memberships (with their users) when they are loaded.
  def member_count
    return team_memberships.count(&:user) if team_memberships.loaded?

    members.count
  end
end
