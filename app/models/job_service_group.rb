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

  enum :text_field, { false: 0, true: 1, option: 2 }, prefix: true
end
