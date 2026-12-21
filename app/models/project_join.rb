# frozen_string_literal: true

class ProjectJoin < ApplicationRecord
  include Ownable

  belongs_to :project_proposal, optional: true
  belongs_to :user, optional: true

  validates :user_id, uniqueness: { scope: :project_proposal_id }

  # Whether the user may remove this join: the member themselves or an admin.
  def removable_by?(user)
    owned_or_administered_by?(user)
  end
end
