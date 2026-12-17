# frozen_string_literal: true

class ProjectProposal < ApplicationRecord
  include Ownable
  include SniffedUploadValidation
  include DisplayUser
  include Categorizable
  include SearchableByText
  include RemovableAttachments

  belongs_to :user, optional: true
  belongs_to :admin, class_name: 'User', foreign_key: 'admin_id', optional: true
  display_user_for :user, :admin
  has_many :project_joins, dependent: :destroy
  has_many :repositories, dependent: :nullify
  has_many :project_proposals,
           class_name: 'ProjectProposal',
           foreign_key: 'linked_project_proposal_id',
           dependent: :nullify
  belongs_to :linked_project_proposal,
             class_name: 'ProjectProposal',
             foreign_key: 'linked_project_proposal_id',
             optional: true

  # Attachments with carousel thumbnail variants, the same sizes as Photo's (see ImageVariants).
  has_many_attached :photos do |attachable|
    attachable.variant :explore, ImageVariants.webp(210 * 2, 230 * 2)
    attachable.variant :photo_slide, ImageVariants.webp(65 * 3, 65)
    attachable.variant :photo_slide_first, ImageVariants.webp(500 * 2, 500)
    attachable.variant :repo_display_wrapper, ImageVariants.webp(450 * 2, 450 * 2)
  end

  validates_sniffed_upload :photos, max_size: IMAGE_MAX_SIZE

  has_many_attached :project_files

  # project files are checked by sniffed content type and size in the model
  # (an invalid file makes the record invalid, so `attach` returns false and nothing is stored;
  # callers that attach one file at a time must check the result - see a9-notes).
  MAX_PROJECT_FILE_SIZE = 100.megabytes
  validates_sniffed_upload :project_files,
                           deny: SniffedUploadValidation::DANGEROUS_FILE_TYPES,
                           max_size: -> { MAX_PROJECT_FILE_SIZE }

  # The scopes are written out below: the generated negative scope for "approved" would clash with the
  # "not_approved" value and Rails warns about it at every boot.
  enum :approved, { not_approved: 0, approved: 1 }, scopes: false
  enum :season, { fall: 0, summer: 1, winter: 2 }, validate: { allow_nil: true }

  # The types the form offers. A proposal sent without a type keeps none.
  PROJECT_TYPES = ["General", "Spécifique au client / Client Specific", "N/A | S/O"].freeze
  validates :project_type, inclusion: { in: PROJECT_TYPES }, allow_nil: true
  # The client types the form offers. A proposal sent without one keeps none.
  CLIENT_TYPES = ["Organization / Organisation", "Individual / Individuel"].freeze
  validates :client_type, inclusion: { in: CLIENT_TYPES }, allow_nil: true

  scope :approved, -> { where(approved: :approved) }
  scope :not_approved, -> { where(approved: :not_approved) }
  # No decision yet: the column is NULL for new proposals and for edited ones sent back for review.
  scope :pending, -> { where(approved: nil) }
  scope :for_year, ->(year) { where(year:) }
  scope :for_season, ->(season) { where(season:) }

  # Sort project proposals by semester, newest year first, proposals without a semester last. Within
  # one semester they are listed by title, as the other proposal pickers are, and then by id so that
  # proposals with the same title always come back in the same order.
  scope :by_semester,
        -> do
          t = ProjectProposal.arel_table
          order(t[:year].desc.nulls_last, t[:season].asc.nulls_last, t[:title].asc, t[:id].asc)
        end

  scope :search,
        ->(query) do
          normalized = query&.strip&.downcase
          return all if normalized.blank?

          n = ActiveRecord::Base.connection.quote(normalized)

          similar = where(<<~SQL, normalized: normalized)
            similarity(LOWER(title), :normalized) > 0.15
            OR similarity(LOWER(client), :normalized) > 0.15
            OR similarity(LOWER(description), :normalized) > 0.15
            OR similarity(LOWER(username), :normalized) > 0.15
          SQL

          matching_text(normalized, :title, :client, :description, :username)
            .or(similar)
            .order(Arel.sql("#{text_contains_sql(:title, normalized)} DESC"))
            .order(Arel.sql("#{text_contains_sql(:client, normalized)} DESC"))
            .order(Arel.sql("#{text_contains_sql(:username, normalized)} DESC"))
            .order(Arel.sql("#{text_contains_sql(:description, normalized)} DESC"))
            .order(Arel.sql("similarity(LOWER(title),       #{n}) DESC"))
            .order(Arel.sql("similarity(LOWER(client),      #{n}) DESC"))
            .order(Arel.sql("similarity(LOWER(username),    #{n}) DESC"))
            .order(Arel.sql("similarity(LOWER(description), #{n}) DESC"))
        end

  validates :username,
            presence: {
              message: 'Veuillez entrer votre nom / Please enter your name.'
            }

  validates :title,
            presence: {
              message:
                'Veuillez entrer le titre du projet / Please enter the project\'s title'
            }

  validates :email,
            presence: {
              message:
                'Veuillez entrer votre addresse couriel / Please enter your email address'
            }

  validates :client,
            presence: {
              message:
                'Veuillez entrer le nom du client / Please enter the client\'s name'
            }

  validates :project_cost,
            numericality: {
              greater_than_or_equal_to: 0,
              message:
                'Coût prévu du projet invalide / Estimated cost can not be below 0'
            }

  validate :season_and_year_together, if: -> { season_changed? || year_changed? }

  before_save do
    self.youtube_link = nil if youtube_link && !YoutubeID.from(youtube_link)
  end

  before_create do
    self.slug = title.downcase.gsub(/[^0-9a-z ]/i, '').gsub(/\s+/, '-')
  end

  before_update do
    self.slug = id_slug
  end

  # Whether the user may change the proposal, and see it before it is approved: its owner or an admin.
  def editable_by?(user)
    owned_or_administered_by?(user)
  end

  # The stored slug is "<id>.<title>". A new record has no id until its row is inserted, so the create path calls
  # this inside its transaction once the record is saved. An edit already stores it (before_update).
  def store_id_slug!
    update_column(:slug, id_slug) unless slug == id_slug
    true
  end

  def id_slug
    "#{id}.#{title.downcase.gsub(/[^0-9a-z ]/i, '').gsub(/\s+/, '-')}"
  end

  # The leading integer of "12", "12-title" or the old "12.title" form names the proposal.
  def self.find_by_param(param)
    id = param.to_s[/\A\d+(?=[-.]|\z)/]
    find_by(id:) if id
  end

  # "<id>-<title>" is the address of a saved proposal; the id alone when the title has no
  # letters or digits. The saved title is used, so a title typed into a form that was
  # refused does not change the address.
  def to_param
    return unless persisted?

    [id, title_in_database.to_s.parameterize.presence].compact.join('-')
  end

  def active_semester_label
    "#{season.capitalize} #{year}" if season && year
  end

  # Saves this new proposal as a revision of +original+. It shares the original's photo and file blobs (nothing is
  # copied, uploaded or moved, so the original keeps every file) and gets a copy of each of its categories. All of it
  # is stored or none of it: a refused step raises ActiveRecord::RecordInvalid and the whole save rolls back.
  def save_as_revision_of!(original)
    transaction do
      save!
      attach_blobs_from!(original.photos, photos)
      attach_blobs_from!(original.project_files, project_files)
      original.categories.each { |category| Category.create!(name: category.name, project_proposal_id: id) }
    end
  end

  def clear_semester
    update(season: nil, year: nil)
  end

  def has_user
    !self.user_id.nil?
  end

  def approval_status
    if approved?
      'Yes'
    elsif not_approved?
      'No'
    else
      'Not validated'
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

  def attach_blobs_from!(old_attachments, attachments)
    return unless old_attachments.attached?

    attachments.attach(old_attachments.map(&:blob)) || raise(ActiveRecord::RecordInvalid, self)
  end

  # A semester is a season and a year together. Proposals saved before this rule may hold only one of
  # them; they are checked when either value is changed, so their other edits are not blocked.
  def season_and_year_together
    errors.add(:base, :semester_incomplete) if season.blank? != year.blank?
  end
end
