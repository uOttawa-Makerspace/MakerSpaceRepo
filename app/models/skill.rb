# A skill type (for example manufacturing or digital) that trainings are grouped under.
class Skill < ApplicationRecord
  # A deleted skill leaves its trainings in place with no skill.
  has_many :trainings, dependent: :nullify
  has_many :learning_modules, through: :trainings

  validates :name, presence: true
end
