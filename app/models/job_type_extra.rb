class JobTypeExtra < ApplicationRecord
  belongs_to :job_type, optional: true
  validates :name, presence: true
end
