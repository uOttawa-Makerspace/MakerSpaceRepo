class LearningModule < ApplicationRecord
  include SniffedUploadValidation
  include Translatable
  include KeepsStoredAttachments
  include WikiLinks
  belongs_to :training, optional: true

  # these are conflicting with models with the same name, remove those first
  # before renaming to something more sensible.
  # The first photo is the module's card and header picture; the others are shown as 80 pixel squares.
  has_many_attached :photos do |attachable| # was: has_many :photos
    attachable.variant :card, ImageVariants.webp(480 * 2, 320 * 2)
    attachable.variant :gallery_thumbnail, ImageVariants.webp(160 * 2, 160 * 2)
  end
  # A new photo must be, by its bytes, a type that is resized (ImageVariants) and at most the photo size limit;
  # photos already attached are not checked again.
  validates_sniffed_upload :photos,
                           allow: ImageVariants::RESIZABLE_TYPES,
                           max_size: -> { Photo::MAX_IMAGE_SIZE },
                           name_fallback: false
  has_many_attached :project_files # was: has_many :repo_files
  has_many_attached :videos # was: has_many :videos
  validates_sniffed_upload :project_files, max_size: DOCUMENT_MAX_SIZE
  validates_sniffed_upload :videos, max_size: VIDEO_MAX_SIZE

  # Normalization runs before validation, but we still want to catch if something breaks.
  # A blank shortcut is stored as nil, so any number of modules can go without one.
  normalizes :shortcut_name,
             with: ->(shortcut_name) do
               shortcut_name.strip.downcase.underscore.parameterize(
                 separator: '_'
               ).presence
             end
  validates :shortcut_name,
            format: { with: /\A[a-zA-Z0-9_]+\z/ },
            uniqueness: { case_sensitive: false },
            allow_blank: true

  # General is no level.
  enum :level, { general: TrainingLevel::GENERAL, **TrainingLevel.enum_values }, validate: true

  # The stored level text ("Beginner"), as the training levels are written; `level` itself reads the key.
  def level_name
    self.class.levels[level]
  end

  # SCORM packages are a zip file
  has_one_attached :scorm_package

  before_save :note_scorm_package_change

  # The unzipped files are attached to this model here. Need to clear if the
  # scorm package changes
  has_many_attached :scorm_package_files

  # The form's SCORM switch. It shows the submitted value after a failed save, and otherwise whether a
  # package is attached, looked up only when the switch is read.
  attribute :scorm_enabled, :boolean

  def scorm_enabled
    value = super
    value.nil? ? scorm_package.attached? : value
  end

  enum :scorm_status,
       { pending: 0, processing: 1, ready: 2, failed: 3 },
       prefix: :scorm

  # A pending/processing extraction older than this has not finished (the job
  # never ran, or its worker died) and is treated as stalled.
  SCORM_STALL_AFTER = 15.minutes

  has_many :learning_module_tracks, dependent: :destroy

  # The English title and description stay in title / description; title_fr / description_fr are
  # optional, and localized_title / localized_description fall back to English when the French is blank.
  translates :title, :description, prefix: 'localized_', bare_en: true

  # The title is capitalised first, so the uniqueness check compares the text that gets stored.
  before_validation :capitalize_title, if: :will_save_change_to_title?
  validates :title, presence: true
  validate :uniqueness
  before_create :set_order

  scope :ordered_by_level,
        -> do
          rank =
            levels.values.each_with_index.reduce(Arel::Nodes::Case.new(arel_table[:level])) do |node, (value, i)|
              node.when(value).then(i)
            end
          order(rank.else(0))
        end

  default_scope { order(:order) }

  # The status column defaults to pending, so it only means something for a
  # module that has a package.
  def scorm_stalled?
    scorm_package.attached? && (scorm_pending? || scorm_processing?) &&
      (scorm_status_changed_at.nil? || scorm_status_changed_at < SCORM_STALL_AFTER.ago)
  end

  # Why the package is not usable, for people who manage the module.
  def scorm_problem
    return unless scorm_package.attached?

    if scorm_failed?
      scorm_error.presence || I18n.t('learning_area.scorm_problem.not_processed')
    elsif scorm_stalled?
      I18n.t('learning_area.scorm_problem.not_finished')
    end
  end

  # The uuid of the folder the extractor put the unpacked files in: new with every extraction, so an address that
  # holds it never answers with a file of another package from a browser's cache.
  def scorm_version
    scorm_prefix.to_s[/\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/]
  end

  # Where the package starts, below scorm_assets. Relative links of its pages stay below the version.
  def scorm_launch_path
    [scorm_version, scorm_entry_point].compact.join('/')
  end

  # The storage key of a requested path, with the current version in front or without one (a page opened before
  # addresses had it). The path of an older version names no file.
  def scorm_asset_key(path)
    path = path.delete_prefix("#{scorm_version}/") if scorm_version
    "#{scorm_prefix}/#{path}"
  end

  # Learner progress is accepted for a package that has been extracted, also
  # while a later upload is being re-extracted.
  def scorm_trackable?
    scorm_package.attached? && scorm_prefix.present?
  end

  def scorm_retryable?
    scorm_package.attached? && (scorm_failed? || scorm_stalled?)
  end

  # Starts a fresh extraction. A run that is still going on from before is
  # superseded: the extractor only publishes if its claim is still current.
  def retry_scorm_extraction
    return false unless scorm_retryable?

    update_columns(
      scorm_status: self.class.scorm_statuses[:pending],
      scorm_status_changed_at: Time.current,
      scorm_error: nil
    )
    ExtractScormJob.perform_later(id)
    true
  end

  # Called by the controller after a save that may have changed the package: queues the extraction for a new
  # package, or purges the extracted files when the package was removed. The files can only be read once the
  # save has committed, so it must not run inside the transaction. It acts once per save and does nothing for a
  # save that left the package alone.
  def process_scorm_package
    changed = @scorm_package_changed
    cleared = @scorm_package_cleared
    @scorm_package_changed = @scorm_package_cleared = false
    return unless changed || cleared

    if scorm_package.attached?
      Rails.logger.info "Queued SCORM extract for learning module #{id}"
      # ExtractScorm purges files eventually.
      ExtractScormJob.perform_later(id)
    else
      scorm_package_files.purge_later
    end
  end

  # Loads, in one query per attachment kind, the photos, videos and project files that every given module without a
  # SCORM package shows on its page. A module with a package shows the package instead, so its files are not loaded.
  def self.preload_content_attachments(modules)
    ActiveRecord::Associations::Preloader.new(
      records: modules.reject { |learning_module| learning_module.scorm_package.attached? },
      associations: { photos_attachments: :blob, videos_attachments: :blob, project_files_attachments: :blob }
    ).call
  end

  def capitalize_title
    self.title = title&.upcase_first
  end

  # The module whose shortcut link this is. The value is normalised like the stored shortcut, and a value
  # that is blank once normalised matches no module, not one that has no shortcut.
  def self.find_by_shortcut!(shortcut)
    where.not(shortcut_name: nil).find_by!(shortcut_name: shortcut)
  end

  # The photos in upload order (by attachment id). Sorts the attachments already loaded when they
  # were preloaded, so a page that preloads them adds no query. Photos not saved yet (a refused
  # form shown again) follow in the order they were sent.
  def photos_in_upload_order
    stored, added = photos.attachments.partition(&:persisted?)
    stored.sort_by(&:id) + added
  end

  private

  # Notes what this save does to the package, for process_scorm_package. It is a new one when it is not the file
  # attached until now, stored already (a direct upload) or not. The edit form sends the current file back when
  # no other is chosen, which is no change.
  # A new package, or the removal of the attached one, puts the status back to pending with a new time. That time is
  # the claim of a running extraction, which therefore publishes nothing.
  def note_scorm_package_change
    change = attachment_changes['scorm_package']
    @scorm_package_changed =
      change.is_a?(ActiveStorage::Attached::Changes::CreateOne) && change.blob != scorm_package_blob
    @scorm_package_cleared = change.is_a?(ActiveStorage::Attached::Changes::DeleteOne)

    # Pending from this save on, so the old package's status is not shown for the new one
    return unless @scorm_package_changed || (@scorm_package_cleared && scorm_package_blob)

    # A job may have written the row since it was loaded: written even when they look unchanged here
    scorm_status_will_change!
    scorm_error_will_change!
    self.scorm_status = :pending
    self.scorm_status_changed_at = Time.current
    self.scorm_error = nil
  end

  def uniqueness
    if LearningModule
         .where(title: self.title, training_id: self.training_id)
         .where.not(id: self.id)
         .count > 0
      errors.add(:title, :taken)
    end
  end

  def set_order
    self.order =
      (
        if LearningModule.maximum(:order).present?
          LearningModule.maximum(:order) + 1
        else
          0
        end
      )
  end
end
