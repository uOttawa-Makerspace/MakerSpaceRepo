class ProficientProjectSession < ApplicationRecord
  belongs_to :proficient_project
  # The staff member who approved the project. They stay the trainer of the certification it granted after their
  # account was soft-deleted, like the trainer of a training session.
  belongs_to :user, -> { including_deleted }, inverse_of: false
  # Read also once it was demoted: this session stays the record of how it was earned.
  belongs_to :certification, -> { unscope(where: :active) }, inverse_of: :proficient_project_session

  # A session always holds the certification it awarded and is the only record of how it was earned,
  # so a session is never deleted.
  before_destroy :refuse_destroy

  enum :level, TrainingLevel.enum_values, validate: true

  def completed?
    certification.present?
  end

  private

  def refuse_destroy
    errors.add(:base, :holds_certification)
    throw :abort
  end
end
