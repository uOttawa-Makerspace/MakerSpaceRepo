# frozen_string_literal: true
require "uri"

class ProficientProject < ApplicationRecord
  include Translatable
  include RemovableAttachments
  # Each session holds the certification it awarded, so a project with sessions cannot be deleted.
  has_many :proficient_project_sessions, dependent: :restrict_with_error
  belongs_to :training, optional: true
  # In upload order: the first photo is the main one on the project page and its card.
  has_many :photos, -> { order(:id) }, dependent: :destroy, inverse_of: :proficient_project
  has_many :repo_files, dependent: :destroy
  has_many :videos, dependent: :destroy
  has_many :project_requirements, dependent: :destroy
  has_many :required_projects, through: :project_requirements
  has_many :inverse_project_requirements,
           class_name: "ProjectRequirement",
           foreign_key: "required_project_id",
           dependent: :destroy
  has_many :inverse_required_projects,
           through: :inverse_project_requirements,
           source: :proficient_project
  has_many :cc_moneys, dependent: :destroy
  has_many :order_items, dependent: :destroy
  has_many :training_requirements, dependent: :destroy
  has_many :project_kits, dependent: :destroy
  belongs_to :drop_off_location, optional: true

  # The CC price is a whole number, never negative (a negative cc made checkout fail; DB CHECK
  # too; the column is an integer, so a fraction would be silently truncated).
  validates :cc, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true

  # The title is capitalised first, so the uniqueness check compares the text that gets stored.
  # Both only run when the title is new or changed, so a project saved before this rule stays editable.
  before_validation :capitalize_title, if: :will_save_change_to_title?
  validates :title, presence: true
  validates :title, uniqueness: { case_sensitive: false }, if: :will_save_change_to_title?
  # The levels the project form offers; a project saved without a level keeps none.
  validates :level, inclusion: { in: TrainingLevel::WITH_GENERAL }, allow_nil: true

  # The English title and description stay in title / description; title_fr / description_fr are
  # optional, and localized_title / localized_description fall back to English when the French is blank.
  translates :title, :description, prefix: "localized_", bare_en: true

  def capitalize_title
    self.title = title.capitalize if title
  end

  # Pairs each submitted training id with the level sent beside it. Lists of different lengths (a training
  # sent without its level) leave a message on the project and raise ActiveRecord::RecordInvalid.
  def training_requirement_pairs(training_ids, levels)
    ids = Array(training_ids)
    levels = Array(levels)
    return ids.zip(levels) if ids.size == levels.size

    errors.add(:base, :training_requirement_levels_missing)
    raise ActiveRecord::RecordInvalid, self
  end

  # Links a training to the project. Raises ActiveRecord::RecordInvalid for a level the form does not offer.
  def create_training_requirements(training_requirements_id, training_requirements_level)
    training_requirements.create!(training: Training.find(training_requirements_id), level: training_requirements_level)
  end

  # Make the project's requirements match the submitted (training, level) pairs:
  # rows no longer listed are removed, missing ones are added, matching rows stay as they are.
  def replace_training_requirements(training_ids, levels)
    wanted = training_requirement_pairs(training_ids, levels).map { |id, level| [id.to_i, level] }.uniq
    transaction do
      training_requirements.reject { |r| wanted.include?([r.training_id, r.level]) }.each(&:destroy)
      kept = training_requirements.reload.map { |r| [r.training_id, r.level] }
      (wanted - kept).each { |id, level| create_training_requirements(id, level) }
    end
  end

  # Removes the ticked video files (by attachment id) of the project's own videos; a video left
  # without a file is removed too. All or none: the rows go in one transaction (inside the edit's own, when called
  # from it) and Active Storage deletes the stored files after the outermost one commits.
  def remove_ticked_videos(ticked)
    ids = RemovableAttachments.ticked_ids(ticked)
    return if ids.empty?

    transaction do
      videos.each do |video|
        removed = video.video.attachments.where(id: ids).destroy_all
        video.destroy if removed.any? && !video.reload.video.attached?
      end
    end
  end

  def extract_urls
    URI.extract(description)
  end

  def extract_valid_urls
    extract_urls.uniq.select do |url|
      uri = URI.parse(url)
      uri.host == "wiki.makerepo.com" || uri.host&.end_with?(".wiki.makerepo.com")
    rescue URI::InvalidURIError
      false
    end
  end
end
