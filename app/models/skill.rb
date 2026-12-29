# A skill type (for example manufacturing or digital) that trainings are grouped under.
class Skill < ApplicationRecord
  # A skill that trainings still use cannot be deleted: they must move to another skill first.
  # Oldest first: every page lists them, and without an order an edited training would move.
  has_many :trainings, -> { order(:id) }, inverse_of: :skill, dependent: :restrict_with_error
  has_many :learning_modules, through: :trainings

  validates :name, presence: true
end
