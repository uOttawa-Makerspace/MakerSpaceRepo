class JobTask < ApplicationRecord
  include PrefixedFileNames
  include SniffedUploadValidation

  belongs_to :job_order
  belongs_to :job_type, optional: true
  belongs_to :job_service, optional: true
  has_many :job_task_options, -> { order(:id) }, dependent: :destroy, inverse_of: :job_task
  has_many :job_options, through: :job_task_options

  # Tasks with an option whose name contains "Expedited".
  scope :expedited, -> { joins(job_task_options: :job_option).where("job_options.name LIKE ?", "%Expedited%") }
  accepts_nested_attributes_for :job_task_options, allow_destroy: true

  has_one :job_task_quote, dependent: :destroy

  delegate :user, to: :job_order

  # A "Need Design Help" task: its wizard has the service step only, and that step submits the order.
  def design_services?
    job_type&.name == JobType::DESIGN_SERVICES
  end

  # True when the task has no job type, or its job type offers services and none is chosen.
  def missing_information?
    job_type.blank? || (job_type.job_service_groups.any? && job_service.blank?)
  end

  # True when the task has a service line (a job service) whose price is missing. A price of 0 is a price; blank
  # is not. The service quantity does not count as a service line: a quote row starts with quantity 1 by default,
  # and the quote form only offers the service fields for a task that has a job service.
  # The quote is read first so a preloaded quote is always used, even for a task without a job service.
  def service_price_missing?
    job_task_quote&.service_price.nil? && job_service_id.present?
  end

  has_many_attached :user_files
  validates :user_files,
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
              if: -> { user_files.attached? }
            }

  has_many_attached :staff_files
  validates_sniffed_upload :user_files, :staff_files, max_size: DOCUMENT_MAX_SIZE
  validates :staff_files,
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
              if: -> { staff_files.attached? }
            }

  # The task's files and its options' files, with their blobs, as preloaded by #prefix_file_names.
  FILE_ASSOCIATIONS = [{ user_files_attachments: :blob }, { staff_files_attachments: :blob },
                       { job_task_options: { option_file_attachment: :blob } }].freeze

  # The custom service the wizard has just made for this task (JobTasksController#use_custom_service!).
  attr_accessor :new_custom_service

  validate :job_service_belongs_to_task, if: :job_service_id_changed?

  # Prefixes the stored names of this task's files, and of its options' files, as set by the actions that attach
  # them, inside the transaction of the save, so a failed rename keeps nothing. Preloaded options and files
  # (FILE_ASSOCIATIONS) are used as loaded.
  def prefix_file_names
    ActiveRecord::Associations::Preloader.new(records: [self], associations: FILE_ASSOCIATIONS).call
    prefix_blob_names(%i[user_files_attachments staff_files_attachments], "#{job_order_id}_")
    job_task_options.each(&:prefix_file_names)
  end

  # The options the task may take, listed by the wizard's options step: those of its job type that are not deleted,
  # plus the deleted ones it already has.
  def available_job_options
    JobOption.joins(:job_types)
             .where(job_types: { id: job_type_id })
             .where("job_options.is_deleted = FALSE OR job_options.id IN (?)",
                    JobTaskOption.where(job_task_id: id).pluck(:job_option_id))
  end

  # For each of the given options, the lowest-id other task of the order that has it selected, as
  # { job_option_id => task id }. Options no other task selected are absent.
  def other_task_ids_using(option_ids)
    job_order.job_tasks.reorder(nil).where.not(id: id).joins(:job_task_options)
             .where(job_task_options: { job_option_id: option_ids })
             .group("job_task_options.job_option_id").minimum("job_tasks.id")
  end

  # This task's row of JobOrder#work_fingerprint: its id, job type, service and the service's name (from
  # +service_names+, by service id), options with their files, and its user and staff files, each sorted. A blank
  # task (no type, service, options or files) has none.
  def work_fingerprint_row(service_names)
    parts = [fingerprint_options, *fingerprint_files]
    return if job_type_id.nil? && job_service_id.nil? && parts.all?(&:empty?)

    [id, job_type_id, job_service_id, service_names[job_service_id], *parts]
  end

  # The task's custom (user-created) service when it is in service_group, else nil. The wizard selects and names the
  # custom choice of that group only.
  def custom_service_in(service_group)
    job_service if job_service&.user_created? && job_service.job_service_group_id == service_group.id
  end

  # Whether the group with service_group_id is a group of the task's job type, the only groups the wizard offers a
  # custom service in.
  def custom_service_group?(service_group_id)
    job_type_id.present? && JobServiceGroup.exists?(id: service_group_id, job_type_id: job_type_id)
  end

  # The task's custom (user-created) service when it is in the group with service_group_id and no other task uses it,
  # else nil. The wizard renames that service in place instead of making a new one.
  def renamable_custom_service_in(service_group_id)
    service = job_service
    return unless service&.user_created? && service.job_service_group_id == service_group_id

    service unless JobTask.where(job_service_id: service.id).where.not(id: id).exists?
  end

  private

  # The blob ids of the task's user files and of its staff files, each sorted.
  def fingerprint_files
    [user_files_attachments.map(&:blob_id).sort, staff_files_attachments.map(&:blob_id).sort]
  end

  # Each option as [job option id, its file's blob id or nil], sorted by both (nil first).
  def fingerprint_options
    job_task_options.map { |o| [o.job_option_id, o.option_file_attachment&.blob_id] }.sort_by { |o| o.map(&:to_i) }
  end

  # Checked only when the task is given a service, so a task keeps one that is deleted later.
  def job_service_belongs_to_task
    return if job_service.blank?

    errors.add(:job_service, :not_available_for_task) if job_service_deleted? || !job_service_fits_task?
  end

  # Whether the service or its group is deleted. The wizard lists neither.
  def job_service_deleted?
    job_service.is_deleted || job_service.job_service_group&.is_deleted
  end

  # A listed service must be in a group of the task's job type; a custom one must be the one just made for this task
  # or already be on a task of this order.
  def job_service_fits_task?
    if job_service.user_created?
      job_service == new_custom_service || job_order.job_tasks.exists?(job_service_id: job_service.id)
    else
      job_type_id.present? && job_service.job_service_group&.job_type_id == job_type_id
    end
  end
end
