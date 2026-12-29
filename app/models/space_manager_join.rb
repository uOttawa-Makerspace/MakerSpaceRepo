class SpaceManagerJoin < ApplicationRecord
  include DisplayUser

  belongs_to :user
  display_user_for :user
  belongs_to :space

  validate :is_admin
  validates_uniqueness_of :user_id, scope: :space_id

  # The space managers as [name, id] options, each once, sorted by name ignoring case.
  def self.supervisor_options
    User.where(id: select(:user_id)).by_name.pluck(:name, :id)
  end

  private

  def is_admin
    errors.add(:base, :must_be_admin) if user.present? && !user.admin?
  end
end
