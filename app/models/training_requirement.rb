class TrainingRequirement < ApplicationRecord
  belongs_to :proficient_project, optional: true
  belongs_to :training, optional: true

  # The levels the project form offers; a requirement saved without a level keeps none.
  validates :level, inclusion: { in: TrainingSession.return_levels }, allow_nil: true
end
