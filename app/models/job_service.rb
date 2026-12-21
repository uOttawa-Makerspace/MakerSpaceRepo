class JobService < ApplicationRecord
  include SoftDelete
  include CopiesOnEdit
  include Translatable
  include SniffedUploadValidation

  # localized_name / localized_description: French on French pages, English otherwise or when blank.
  # Services typed by customers (user_created) have no French text, so they read as typed.
  translates :name, :description, prefix: "localized_", bare_en: true

  belongs_to :job_service_group, optional: true
  has_and_belongs_to_many :job_orders

  validates :name, presence: true

  has_many_attached :files
  validates_sniffed_upload :files, max_size: DOCUMENT_MAX_SIZE
  validates :files,
            file_content_type: {
              allow: %w[
                application/pdf
                image/svg+xml
                text/html
                model/stl
                application/vnd.ms-pki.stl
                application/octet-stream
                text/plain
                model/x.stl-binary
                model/x.stl-binary
                text/x.gcode
                image/vnd.dxf
                image/x-dxf
                model/x.stl-ascii
              ],
              if: -> { files.attached? }
            }

  scope :not_user_created, -> { where(user_created: false) }
end
