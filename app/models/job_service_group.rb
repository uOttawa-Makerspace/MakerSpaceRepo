class JobServiceGroup < ApplicationRecord
  include SoftDelete
  include Translatable

  # localized_name / localized_description: French on French pages, English otherwise or when blank.
  translates :name, :description, prefix: "localized_", bare_en: true

  belongs_to :job_type, optional: true
  has_many :job_order
  has_many :job_services

  validates :name, presence: true, uniqueness: true
  validates :job_type_id, presence: true
  validate :job_type_kept_while_used, on: :update, if: :job_type_id_changed?

  enum :text_field, { false: 0, true: 1, option: 2 }, prefix: true, validate: { allow_nil: true }

  # A group's job type can move only while no task uses one of its services, so a task never ends up on a service
  # of a group outside its own job type.
  def job_type_changeable?
    !JobTask.exists?(job_service_id: job_services.select(:id))
  end

  private

  def job_type_kept_while_used
    errors.add(:job_type_id, :used_by_tasks) unless job_type_changeable?
  end
end
