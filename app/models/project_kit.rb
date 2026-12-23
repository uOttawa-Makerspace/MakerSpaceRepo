class ProjectKit < ApplicationRecord
  include DisplayUser

  belongs_to :user, optional: true
  display_user_for :user
  belongs_to :proficient_project, optional: true
  validates :user, presence: true
  validates :proficient_project, presence: true
end
