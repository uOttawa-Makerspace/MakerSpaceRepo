# A skill type (for example manufacturing or digital) that trainings are grouped under.
class Skill < ApplicationRecord
  # A skill that trainings still use cannot be deleted: they must move to another skill first.
  has_many :trainings, dependent: :restrict_with_error
  has_many :learning_modules, through: :trainings

  validates :name, presence: true
end
