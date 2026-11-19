class LearningModule < ApplicationRecord
  include Filterable
  include SniffedUploadValidation
  include Translatable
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

  enum :level,
       {
         # AKA 'no level'
         general: 'General',
         beginner: 'Beginner',
         intermediate: 'Intermediate',
         advanced: 'Advanced'
       },
       validate: true

  # The stored level text ("Beginner"), as the training levels are written; `level` itself reads the key.
  def level_name
    self.class.levels[level]
  end

  # SCORM packages are a zip file
  has_one_attached :scorm_package

  # Check if we need to reprocess package. We need the is_a? check because
  # sometimes no file is uploaded.
  before_save -> do
    new_blob = attachment_changes['scorm_package']
    @scorm_package_changed =
      new_blob.is_a?(ActiveStorage::Attached::Changes::CreateOne) &&
        !new_blob.blob.persisted?
    @scorm_package_cleared =
      new_blob.is_a?(ActiveStorage::Attached::Changes::DeleteOne)

    # Reset status to pending immediately when a new zip is uploaded
    if @scorm_package_changed
      self.scorm_status = :pending
      self.scorm_status_changed_at = Time.current
      self.scorm_error = nil
    end
  end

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

  validates :title, presence: true
  validate :uniqueness
  before_save :capitalize_title
  before_create :set_order

  scope :filter_by_level, ->(level) { where(level: level) }
  scope :ordered_by_level,
        -> do
          rank =
            levels.values.each_with_index.reduce(Arel::Nodes::Case.new(arel_table[:level])) do |node, (value, i)|
              node.when(value).then(i)
            end
          order(rank.else(0))
        end

  default_scope { order(:order) }

  def scorm_asset_url(relative_path)
    if relative_path.include?('..')
      raise ArgumentError, 'Path traversal detected'
    end

    Rails.application.routes.url_helpers.scorm_asset_learning_area_url(
      self,
      path: relative_path,
      host: Rails.application.credentials.host
    )
  end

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
    self.title = title.upcase_first
  end

  # The module whose shortcut link this is. The value is normalised like the stored shortcut, and a value
  # that is blank once normalised matches no module, not one that has no shortcut.
  def self.find_by_shortcut!(shortcut)
    where.not(shortcut_name: nil).find_by!(shortcut_name: shortcut)
  end

  def self.filter_by_attribute(attribute, value)
    if attribute == 'level'
      filter_by_level(value)
    elsif attribute == 'category'
      joins(:training).where(trainings: { name: value })
    elsif attribute == 'search'
      sanitized = sanitize_sql_like(value)
      # Matches the English or the French title and description.
      where(
        'LOWER(title) LIKE LOWER(:term) OR LOWER(title_fr) LIKE LOWER(:term) OR
        LOWER(level) LIKE LOWER(:term) OR
        LOWER(description) LIKE LOWER(:term) OR LOWER(description_fr) LIKE LOWER(:term)',
        term: "%#{sanitized}%"
      )
    else
      self
    end
  end

  def extract_urls
    URI.extract(self.description)
  end

  def extract_valid_urls
    extract_urls.uniq.select do |url|
      uri = URI.parse(url)
      uri.host == 'wiki.makerepo.com' ||
        uri.host&.end_with?('.wiki.makerepo.com')
    rescue URI::InvalidURIError
      false
    end
  end

  # The photos in upload order (by attachment id). Sorts the attachments already loaded when they
  # were preloaded, so a page that preloads them adds no query. Photos not saved yet (a refused
  # form shown again) follow in the order they were sent.
  def photos_in_upload_order
    stored, added = photos.attachments.partition(&:persisted?)
    stored.sort_by(&:id) + added
  end

  private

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
