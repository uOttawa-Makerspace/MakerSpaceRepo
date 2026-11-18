class JobOption < ApplicationRecord
  include SoftDelete
  include CopiesOnEdit

  has_and_belongs_to_many :job_types
  validates :name, presence: true, uniqueness: true
  validates :fee, presence: true

  has_many :job_task_options
  has_many :job_tasks, through: :job_task_options

  has_many_attached :files
end
