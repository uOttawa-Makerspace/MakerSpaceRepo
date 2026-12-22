# A skill type (for example manufacturing or digital) that trainings are grouped under.
class Skill < ApplicationRecord
  # A skill that trainings still use cannot be deleted: they must move to another skill first.
  # In the order they were made, which carries meaning (Shop Fundamentals before Lathe, CNC Training 1 before 2).
  has_many :trainings, -> { order(:id) }, dependent: :restrict_with_error, inverse_of: :skill
  has_many :learning_modules, through: :trainings

  validates :name, presence: true
end
