class JobTaskOption < ApplicationRecord
  include PrefixedFileNames
  include SniffedUploadValidation

  belongs_to :job_task
  belongs_to :job_option

  # What the wizard's options step may save (context :wizard). Checked only when the row is given an option, so a
  # saved row still saves after its option is deleted.
  validate :job_option_available_to_task, on: :wizard, if: :job_option_id_changed?

  has_one_attached :option_file
  validates_sniffed_upload :option_file, max_size: DOCUMENT_MAX_SIZE
  validates :option_file,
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
                image/png
                image/jpeg
                image/webp
              ],
              if: -> { option_file.attached? }
            }

  # Prefixes the stored name of the option file with JMTS, as set by the action that attaches it.
  def prefix_file_names
    prefix_blob_names(%i[option_file_attachment], "JMTS_", already: "JMTS")
  end

  private

  # One of JobTask#available_job_options and, when job-wide, on no other task of the order. A missing option or task
  # is left to belongs_to.
  def job_option_available_to_task
    return if job_option.blank? || job_task.blank?

    refusal = job_option_refusal
    errors.add(:base, refusal) if refusal
  end

  def job_option_refusal
    return :option_not_available unless job_task.available_job_options.exists?(job_option.id)

    :option_on_another_task if job_option.is_job_wide && job_task.other_task_ids_using([job_option.id]).any?
  end
end
