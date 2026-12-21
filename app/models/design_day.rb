class DesignDay < ApplicationRecord
  include SniffedUploadValidation

  has_many :design_day_schedules, dependent: :destroy
  # Floorplans are uploaded as large scans; :preview is the copy the Design Day app shows in its tiles.
  has_many_attached :floorplans do |attachable|
    attachable.variant :preview, ImageVariants.webp(1600, 1600)
  end

  validates_sniffed_upload :floorplans, max_size: IMAGE_MAX_SIZE

  # Floorplans are listed in upload order everywhere: the admin form, the legacy data endpoint and /api/v1, whose
  # titles, days and URLs are parallel lists. has_many_attached gives its attachments no order, so the two
  # associations it defines are declared again with its options plus an order; preloading them orders too. The
  # blobs come second because a :through association must follow the one it goes through.
  has_many :floorplans_attachments, -> { where(name: "floorplans").order(:id) },
           as: :record, class_name: "ActiveStorage::Attachment", inverse_of: :record, dependent: :destroy
  has_many :floorplans_blobs, through: :floorplans_attachments, class_name: "ActiveStorage::Blob", source: :blob

  accepts_nested_attributes_for :design_day_schedules,
                                allow_destroy: true,
                                reject_if: :all_blank
  validates_associated :design_day_schedules

  validates :day, presence: true

  default_scope { order(day: :desc) }

  # The database allows one row. When two first visits race, the loser's insert is refused and it reads the winner's row.
  def self.instance
    first || transaction(requires_new: true) { create!(day: Time.zone.today, sheet_key: "", is_live: false) }
  rescue ActiveRecord::RecordNotUnique
    first
  end

  # The row that is saved, or an unsaved default with the values instance would create.
  # Reads use this so they never write. The floorplan files come with it, so listing them reads no row per
  # floorplan (not with_attached_floorplans: that also loads the previews, which the legacy data does not use).
  def self.current
    includes(floorplans_attachments: :blob).first || new(day: Time.zone.today, sheet_key: "", is_live: false)
  end

  def can_be_published?
    is_live && sheet_key.present?
  end

  def semester
    Semester.containing(day).term.to_sym
  end

  # day.year
  delegate :year, to: :day

  def floorplan_urls
    floorplans.map(&:url) if floorplans.attached?
  end

  def floorplan_titles
    if floorplans.attached?
      floorplans.map { |floorplan| floorplan.metadata[:floorplan_title] }
    end
  end

  # Saves the form: the design day with its schedules and floorplans, and each floorplan's title and day, which go in
  # its file's metadata (matched by position; the form lists existing plans in upload order, then new uploads).
  # All of it is stored or none of it. False when the design day itself is refused; raises when a floorplan's
  # details cannot be stored, after rolling everything back.
  def update_with_floorplan_details(attributes, titles, days)
    transaction do
      next false unless update(attributes)

      floorplans.each_with_index do |floorplan, index|
        blob = floorplan.blob
        details = { floorplan_title: titles[index], floorplan_day: days[index].presence || "1" }
        blob.update!(metadata: blob.metadata.merge(details))
      end
      true
    end
  end

  # Queues the making of each floorplan's preview, so the first visitor does not wait for it. Called by the
  # admin update once the floorplans are saved. The job skips a preview that is already made.
  def prepare_floorplan_previews_later
    floorplans.select { |floorplan| ImageVariants.resizable?(floorplan) }.each do |floorplan|
      ActiveStorage::TransformJob.perform_later(floorplan.blob, floorplan.variant(:preview).variation.transformations)
    end
  end

  # Design day (1 or 2) each floorplan belongs to.
  # Floorplans uploaded before days existed default to day 1.
  def floorplan_days
    if floorplans.attached?
      floorplans.map do |floorplan|
        (floorplan.metadata[:floorplan_day].presence || 1).to_i
      end
    end
  end
end
