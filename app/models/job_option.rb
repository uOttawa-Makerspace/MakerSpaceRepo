class JobOption < ApplicationRecord
  include SoftDelete
  include CopiesOnEdit
  include Translatable
  include SniffedUploadValidation

  # localized_name / localized_description: French on French pages, English otherwise or when blank.
  # Shopify draft order lines keep the English name (JobOrder#task_quote_lines).
  translates :name, :description, prefix: "localized_", bare_en: true

  has_and_belongs_to_many :job_types
  validates :name, presence: true, uniqueness: true
  validates :fee, presence: true

  has_many :job_task_options
  has_many :job_tasks, through: :job_task_options

  has_many_attached :files
  validates_sniffed_upload :files, max_size: DOCUMENT_MAX_SIZE
end
