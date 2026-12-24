# frozen_string_literal: true

class Repository < ApplicationRecord
  include BCrypt
  include Categorizable
  include Reputable
  include Hideable
  include Makeable
  include DisplayUser
  require 'bcrypt'

  # The words search matches (a column PostgreSQL computes from title and description), read in SQL only by
  # Repository::Search: records do not load it.
  self.ignored_columns += ["search_vector"]

  # There's two ways to reach a user, one is the user that created the repo
  # NOTE: I have a suspicion this might be unused.
  belongs_to :owner, class_name: 'User', foreign_key: 'user_id'
  # The name in the address of a project whose owner is gone. Usernames are letters and digits only, so no account
  # can take it; the page itself is found by id or slug.
  OWNERLESS_ADDRESS_NAME = "deleted-user"

  # And the rest of the members added to the repo
  has_and_belongs_to_many :users
  # The owner and the members with deleted accounts included: what reports name.
  display_user_for :user
  display_users_for :users
  belongs_to :project_proposal, optional: true

  has_many :photos, -> { order(position: :asc, id: :asc) }, dependent: :destroy, inverse_of: :repository
  # https://api.rubyonrails.org/classes/ActiveRecord/NestedAttributes/ClassMethods.html
  # This method requires us to mark photos for deletion.
  # TODO: Move the attachments into a concern?
  accepts_nested_attributes_for :photos, allow_destroy: true
  validates_associated :photos

  has_many :repo_files, dependent: :destroy, inverse_of: :repository
  accepts_nested_attributes_for :repo_files, allow_destroy: true
  validates_associated :repo_files

  has_many :equipments, dependent: :destroy
  has_many :comments, dependent: :destroy
  has_many :likes, dependent: :destroy
  has_many :makes, class_name: 'Repository', foreign_key: 'make_id', dependent: :nullify
  belongs_to :parent,
             -> { including_hidden },
             class_name: 'Repository',
             foreign_key: 'make_id',
             optional: true

  scope :public_repos, -> { where(share_type: 'public') }

  # The repositories a viewer may open: public ones, and private ones the viewer owns or is a member
  # of, or has unlocked with the password (unlocked_ids, from RepositoryUnlocks#ids); staff and admins
  # see all. The same rule as SessionsController#repository_unlocked?, as a scope.
  def self.viewable_by(viewer, unlocked_ids = [])
    return all if viewer.staff?

    open_to_anyone = public_repos.or(where(id: unlocked_ids))
    # A guest owns nothing and is a member of nothing (as owned_by?), including projects without an owner.
    viewer.id.blank? ? open_to_anyone : open_to_anyone.or(owned_or_joined_by(viewer))
  end

  def self.owned_or_joined_by(user)
    member_ids = unscoped.joins(:users).where(users: { id: user.id }).select(:id)
    where(user_id: user.id).or(where(id: member_ids))
  end
  private_class_method :owned_or_joined_by

  # The category column that repositories had before categories were records, by the slug of the page that lists them.
  OLD_CATEGORIES = {
    "internet-of-things" => "Internet of Things",
    "virtual-reality" => "Virtual Reality",
    "health-sciences" => "Bio-Medical",
    "mobile-development" => "Mobile",
    "other-projects" => "3D-Model",
    "wearable" => "Wearables"
  }.freeze

  # The repositories filed under any of these category slugs, by a category or by the old category column.
  def self.filed_under(slugs)
    where(id: Category.with_slug(slugs).select(:repository_id))
      .or(where(category: OLD_CATEGORIES.values_at(*slugs.map { |slug| ProjectLabel.slug(slug) }).compact))
  end

  # What a repository card shows: the owner's username and the first photo.
  CARD_DATA = [:owner, { photos: { image_attachment: :blob } }].freeze
  scope :with_card_data, -> { includes(*CARD_DATA) }

  # with_card_data for repositories already loaded, for cards that are not always drawn (a cached fragment).
  def self.load_card_data(repositories)
    ActiveRecord::Associations::Preloader.new(records: repositories, associations: CARD_DATA).call
  end

  # The repositories matching a search text in English or French, most relevant first after any order already
  # chosen (Repository::Search).
  def self.search(text) = Search.new(text).within(all)

  def self.license_options
    [
      'Creative Commons - Attribution',
      'Creative Commons - Attribution - Share Alike',
      'Creative Commons - Attribution - No Derivatives',
      'Creative Commons - Attribution - Non-Commercial',
      'Attribution - Non-Commercial - Share Alike',
      'Attribution - Non-Commercial - No Derivatives'
    ]
  end

  # Hidden repositories hold their title too. The unique index on (user_id, title) enforces the same rule in the
  # database; a save that loses a race for a title gets the same error as one that fails this validation.
  TITLE_INDEX = "index_repositories_on_user_id_and_title"
  validates :title, presence: true, uniqueness: { scope: :user_id } # :owner

  validates :share_type, inclusion: { in: %w[public private], message: '' }

  validates :password, presence: true, if: :private?

  # The new and edit forms require a description. Older repositories saved without one keep saving through
  # every other path.
  validates :description, presence: true, on: :form

  # This seems to work fine for limiting association counts.
  # Between 1 and 10 gallery photos per repository.
  validates :photos,
            length: {
              maximum: 10,
              minimum: 1
            }

  # validates :category,
  #           inclusion: { within: CategoryOption.show_options },
  #           presence: { message: "A category is required."},
  #           length: {maximum: 5, message:"You may only select 5 categories."}
  before_save do
    self.youtube_link = nil if youtube_link && !YoutubeID.from(youtube_link)
  end

  before_create do
    self.slug = title.downcase.gsub(/[^0-9a-z ]/i, '').gsub(/\s+/, '-')
  end

  before_update do
    self.slug = id_slug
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

  # The gallery photos in display order, with the image attachments and blobs the gallery reads.
  def gallery_photos
    photos.includes(image_attachment: :blob)
  end

  # The first photo at the named variant size (see ImageVariants), or nil without photos.
  def thumbnail_variant(variant)
    return unless photos.any?

    ImageVariants.at_size(photos.first.image, variant)
  end

  def private?
    share_type.eql?('private')
  end

  # The username in the project's address: the owner's, see OWNERLESS_ADDRESS_NAME without one.
  def user_username
    owner&.username || OWNERLESS_ADDRESS_NAME
  end

  # Whether +username+, from an address of the project, names its owner (see user_username), in any case.
  def addressed_as?(username)
    user_username.casecmp?(username.to_s)
  end

  # The owner (user_id). A guest (User.new) is never an owner.
  def owned_by?(user)
    return false if user.nil? || user.id.blank?

    user_id == user.id
  end

  # The owner or a member of the habtm `users`.
  def editable_by?(user)
    owned_by?(user) || (user&.id.present? && users.include?(user))
  end

  # Adds the user as a member. The repository is saved first, so when it cannot be saved (errors say why) no
  # membership is stored; answers whether the user was added.
  def add_member(user)
    return false unless save

    users << user
    true
  end

  # What deleting an account does to the repositories it owns (repositories.user_id), inside the
  # caller's transaction (User.delete_account!). A repository passes to the member with the lowest id
  # who can sign in (not deleted, deactivated or locked) and owns no repository, hidden ones
  # included, with the same title (the title validation is exact and per owner); if there is no
  # such member it is hidden.
  # The deleted user keeps their membership rows (members are listed through User's default scope,
  # so they are not shown), and repositories they only collaborate on are not touched. The rows are
  # written without validations and callbacks so the slug (and so the address) stays as it was;
  # updated_at follows the change, and the cached zip is dropped once the transaction commits.
  def self.release_owned_by!(user)
    where(user_id: user.id).order(:id).lock.to_a.each do |repository|
      new_owner = User.can_sign_in
                      .where(id: repository.users.where.not(id: user.id).select(:id))
                      .where('NOT EXISTS (SELECT 1 FROM repositories owned WHERE owned.user_id = users.id AND owned.title = ?)',
                             repository.title)
                      .order(:id).lock('FOR SHARE').first
      changes = new_owner ? { user_id: new_owner.id } : { deleted: true, hidden_reason: "account_deleted" }
      repository.update_columns(changes.merge(updated_at: Time.current))
      clear_zip_cache_after_commit(repository)
    end
  end

  # Brings back what release_owned_by! hid: the repositories still owned by the user that were hidden
  # by the account deletion. One the user or an admin deleted, or one hidden before the reason was
  # recorded, stays hidden. A repository handed to another member has a different owner and stays
  # with them.
  def self.restore_hidden_for!(user)
    unscoped.where(user_id: user.id, deleted: true, hidden_reason: :account_deleted).find_each do |repository|
      repository.update_columns(deleted: false, hidden_reason: nil, updated_at: Time.current)
      clear_zip_cache_after_commit(repository)
    end
  end

  # A rollback leaves the cached zip alone.
  def self.clear_zip_cache_after_commit(repository)
    ActiveRecord.after_all_transactions_commit { repository.clear_zip_cache }
  end
  private_class_method :clear_zip_cache_after_commit

  def pword
    @pword ||= Password.new(password)
  end

  # What counts as a typed password: text that is not empty (spaces count). A list or a hash is not text, and BCrypt
  # takes no text that holds a NUL character.
  def self.typed_password?(value)
    value.is_a?(String) && !value.empty? && !value.include?("\0")
  end

  # Whether +typed+ is the password of this project.
  def opened_by?(typed)
    self.class.typed_password?(typed) && password.present? && pword == typed
  end

  def pword=(new_password)
    pass = BCrypt::Password.create(new_password)
    self.password = pass
  end

  def zip_path
    Repository::ZipCache.directory.join("makerepo_#{id}.zip")
  end

  def clear_zip_cache
    File.delete(zip_path) if File.exist?(zip_path)
  rescue SystemCallError => e
    # The stale zip stays on disk until the next build replaces it.
    HandledError.report(e, severity: :warning, source: "repository.clear_zip_cache", repository_id: id)
  end

  private

  # A save that loses a race for a title runs in its own savepoint, so an enclosing transaction stays usable.
  def create_or_update(...)
    transaction(requires_new: true) { super }
  rescue ActiveRecord::RecordNotUnique => e
    raise unless e.message.include?(TITLE_INDEX)

    errors.add(:title, :taken)
    false
  end

  # validates :license,
  #   inclusion: { within: license_options },
  #   presence: { message: "A license is required."}
end
