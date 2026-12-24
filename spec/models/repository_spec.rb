# frozen_string_literal: true

require "rails_helper"
include BCrypt

RSpec.describe Repository, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  describe "Association" do
    context "has_many" do
      it { should have_many(:photos) }
      it { should have_many(:repo_files) }
      it { should have_many(:categories) }
      it { should have_many(:equipments) }
      it { should have_many(:comments) }
      it { should have_many(:likes) }
      it { should have_many(:makes) }
    end

    context "belongs_to" do
      it { should belong_to(:project_proposal).without_validating_presence }
      it { should belong_to(:parent).without_validating_presence }
    end

    context "has_and_belongs_to_many" do
      it { should have_and_belong_to_many(:users) }
    end
  end

  describe "a save that hits a unique violation" do
    it "turns a lost race for the title into a title error" do
      existing = create(:repository, title: "Race Title")
      repo = build(:repository, owner: existing.owner, title: "Race Title")
      allow(repo).to receive(:_create_record).and_raise(
        ActiveRecord::RecordNotUnique.new("PG::UniqueViolation: duplicate key value violates unique constraint \"#{Repository::TITLE_INDEX}\"")
      )

      expect(repo.save(validate: false)).to be(false)
      expect(repo.errors.added?(:title, :taken)).to be(true)
    end

    it "re-raises a violation of any other unique index, without a title error" do
      repo = build(:repository)
      allow(repo).to receive(:_create_record).and_raise(
        ActiveRecord::RecordNotUnique.new("PG::UniqueViolation: duplicate key value violates unique constraint \"index_repositories_on_something_else\"")
      )

      expect { repo.save! }.to raise_error(ActiveRecord::RecordNotUnique, /something_else/)
      expect(repo.errors[:title]).to be_empty
    end
  end

  describe "Scopes" do
    context "public_repo" do
      it "should only get private repos" do
        create(:repository)
        create(:repository, :private)
        repo_count = Repository.all.count
        expect(Repository.public_repos.count).to eq(repo_count - 1)
      end
    end
  end

  describe "Validations" do
    context "description" do
      it "is required by the new and edit forms only, so older repositories without one still save" do
        repository = create(:repository)
        repository.update_column(:description, "")
        expect(repository.reload).to be_valid
        expect(repository.update(title: "Renamed")).to be(true)
        expect(repository.valid?(%i[update form])).to be(false)
        expect(repository.errors[:description]).to eq(["Project description is required."])
      end
    end

    context "title" do
      subject { build :repository }
      it { should allow_value("johndoe").for(:title) }
      it do
        should validate_presence_of(:title).with_message(
                 "Project title is required."
               )
      end
      it do
        should validate_uniqueness_of(:title).scoped_to(
                 :user_id
               ).with_message("Project title is already in use.")
      end
    end

    context "title held by a hidden repository" do
      it "still counts as taken, for the same owner only" do
        hidden = create(:repository, title: "Hidden Title")
        hidden.hide!(by: hidden.owner)

        expect(build(:repository, owner: hidden.owner, title: "Hidden Title")).not_to be_valid
        expect(build(:repository, owner: hidden.owner, title: "hidden title")).to be_valid
        expect(build(:repository, title: "Hidden Title")).to be_valid
      end
    end

    context "share type" do
      it { should_not allow_value("Nothing").for(:share_type) }
      it { should allow_value("public", "private").for(:share_type) }
    end

    context "password private" do
      subject { build(:repository, :private) }
      it do
        should validate_presence_of(:password).with_message(
                 "Password is required for private projects"
               )
      end
    end

    context "password public" do
      subject { build(:repository) }
      it { should_not validate_presence_of(:password) }
    end
  end

  describe "Before save" do
    context "youtube_link" do
      it "should make youtube_link nil" do
        pp = create(:repository)
        expect(pp.youtube_link).to be(nil)
      end

      it "should return nil (bad link)" do
        pp = create(:repository, :broken_link)
        expect(pp.youtube_link).to be(nil)
      end

      it "should return nil (good link)" do
        pp = create(:repository, :working_link)
        expect(pp.youtube_link).to eq(
          "https://www.youtube.com/watch?v=AbcdeFGHIJLK"
        )
      end
    end

    context "self.slug" do
      it "should get the right slug" do
        repo = create(:repository, title: "ABC Abc")
        expect(repo.slug).to eq("abc-abc")
      end
    end
  end

  describe "methods" do
    context "#private?" do
      it "shoudn't be private" do
        repo = create(:repository)
        expect(repo.private?).to be_falsey
      end

      it "should be private" do
        repo = create(:repository, :private)
        expect(repo.private?).to be_truthy
      end
    end

    context "#opened_by?" do
      let!(:private_repo) { create(:repository, :private) }

      it "is false for other words" do
        expect(private_repo.opened_by?("somethingelse")).to be(false)
      end

      it "is true for the password" do
        expect(private_repo.opened_by?("abc")).to be(true)
      end
    end

    context "#pword=", mutant_expression: ["Repository", "Repository#pword="] do
      it "should return a new password" do
        repo = create(:repository, :private)
        @repository = Repository.find(repo.id)
        @repository.pword = "abcd"
        @repository.save
        expect(Repository.last.password).not_to eq(
          "$2a$12$fJ1zqqOdQVXHt6GZVFWyQu2o4ZUU3KxzLkl1JJSDT0KbhfnoGUvg2"
        )
      end
    end
  end

  describe "#owned_by? and #editable_by?" do
    let(:owner) { create(:user, :regular_user) }
    let(:member) { create(:user, :regular_user) }
    let(:stranger) { create(:user, :regular_user) }
    let(:repository) { create(:repository, owner: owner).tap { |r| r.users << member } }

    it "names only the owner as owner" do
      expect(repository.owned_by?(owner)).to be(true)
      expect(repository.owned_by?(member)).to be(false)
      expect(repository.owned_by?(stranger)).to be(false)
      expect(repository.owned_by?(User.new)).to be(false)
      expect(repository.owned_by?(nil)).to be(false)
    end

    it "lets the owner and members edit, and nobody else" do
      expect(repository.editable_by?(owner)).to be(true)
      expect(repository.editable_by?(member)).to be(true)
      expect(repository.editable_by?(stranger)).to be(false)
      expect(repository.editable_by?(User.new)).to be(false)
      expect(repository.editable_by?(nil)).to be(false)
    end
  end

  describe "#add_member" do
    let(:owner) { create(:user, :regular_user) }
    let(:newbie) { create(:user, :regular_user) }
    let(:repository) { create(:repository, owner: owner, title: "Laser Lamp", users: [owner]) }

    it "stores the user as a member, saves the repository and answers true" do
      expect(repository.add_member(newbie)).to be(true)
      expect(Repository.find(repository.id).users).to contain_exactly(owner, newbie)
      expect(repository.reload.slug).to eq("#{repository.id}.laser-lamp")
    end

    it "stores nothing and answers false with the reason when the repository cannot be saved" do
      repository.update_columns(title: "")
      expect(repository.add_member(newbie)).to be(false)
      expect(repository.errors[:title]).to be_present
      expect(Repository.find(repository.id).users).to eq([owner])
    end
  end

  describe "#gallery_photos" do
    it "returns the photos in position order with their images and blobs loaded" do
      repository = create(:repository)
      create(:photo, repository: repository, position: 2)
      create(:photo, repository: repository, position: 1)
      photos = Repository.find(repository.id).gallery_photos.to_a
      expect(photos.map(&:position)).to eq([0, 1, 2])
      expect(photos.map(&:id)).to eq(repository.photos.reload.map(&:id))
      expect(photos).to all(satisfy { |photo| photo.association(:image_attachment).loaded? && photo.image_attachment.association(:blob).loaded? })
    end
  end

  describe "photos with the same position" do
    # The lower id is rewritten last, so the table stores it after the higher one: only the id order puts it first.
    let(:repository) { create(:repository) }
    let!(:photos) do
      first = repository.photos.first
      second = create(:photo, repository: repository, position: first.position)
      first.update_columns(position: first.position, created_at: second.created_at)
      [first, second]
    end

    it "lists them in id order, read alone, preloaded and through the ordered scope" do
      expect(Repository.find(repository.id).photos.to_a).to eq(photos)
      expect(Repository.includes(:photos).find(repository.id).photos.to_a).to eq(photos)
      expect(Photo.where(repository: repository).ordered.to_a).to eq(photos)
    end
  end

  describe ".license_options" do
    it "offers these licences, in this order" do
      expect(Repository.license_options).to eq(
        [
          "Creative Commons - Attribution",
          "Creative Commons - Attribution - Share Alike",
          "Creative Commons - Attribution - No Derivatives",
          "Creative Commons - Attribution - Non-Commercial",
          "Attribution - Non-Commercial - Share Alike",
          "Attribution - Non-Commercial - No Derivatives"
        ]
      )
    end
  end

  describe ".viewable_by" do
    let(:viewer) { create(:user, :regular_user) }
    let!(:open_repo) { create(:repository) }
    let!(:own) { create(:repository, :private, owner: viewer) }
    let!(:shared) { create(:repository, :private).tap { |r| r.users << viewer } }
    let!(:unlocked) { create(:repository, :private) }
    let!(:closed) { create(:repository, :private).tap { |r| r.users << create(:user, :regular_user) } }

    it "shows public, owned, member and unlocked repositories to a regular user" do
      expect(Repository.viewable_by(viewer, [unlocked.id])).to contain_exactly(open_repo, own, shared, unlocked)
      expect(Repository.viewable_by(viewer)).to contain_exactly(open_repo, own, shared)
    end

    it "narrows the list it is called on" do
      expect(Repository.where(id: [open_repo.id, closed.id]).viewable_by(viewer)).to contain_exactly(open_repo)
    end

    it "shows a guest the public repositories only" do
      expect(Repository.viewable_by(User.new)).to contain_exactly(open_repo)
    end

    it "shows a guest no project for having no owner" do
      without_owner = create(:repository, :private).tap { |r| r.update_columns(user_id: nil) }
      expect(Repository.viewable_by(User.new)).to contain_exactly(open_repo)
      expect(Repository.viewable_by(User.new, [without_owner.id])).to contain_exactly(open_repo, without_owner)
    end

    it "shows everything to staff" do
      expect(Repository.viewable_by(create(:user, :staff))).to contain_exactly(open_repo, own, shared, unlocked, closed)
    end
  end

  describe ".release_owned_by!",
           mutant_expression: ["Repository.release_owned_by!", "Repository.clear_zip_cache_after_commit"] do
    let(:leaving) { create(:user, :regular_user) }
    let(:partner) { create(:user, :regular_user) }
    let(:old) { 1.day.ago.change(usec: 0) }

    def owned(title, members)
      create(:repository, owner: leaving, title: title, users: members).tap do |r|
        r.update_columns(updated_at: old, slug: "#{r.id}.kept")
      end
    end

    include_context "own zip cache folder"

    def stored(repository) = Repository.unscoped.find(repository.id)

    def cache_zip(repository) = File.write(repository.zip_path, "zip")

    it "hands each owned repository to the member with the lowest id who can sign in" do
      create(:user, :regular_user) # not a member, and older than every member
      deactivated = create(:user, :regular_user).tap(&:deactivate!)
      locked = create(:user, :regular_user).tap { |u| u.update_columns(locked: true) }
      first = create(:user, :regular_user)
      second = create(:user, :regular_user)
      repos = ["Lamp", "Chair"].map { |title| owned(title, [leaving, deactivated, locked, second, first]) }
      first.update_columns(updated_at: Time.current)
      read_rows_in_stored_order
      now = whole_second_now

      travel_to(now) { Repository.release_owned_by!(leaving) }

      repos.each do |repository|
        expect(stored(repository)).to have_attributes(user_id: first.id, deleted: false, hidden_reason: nil,
                                                      updated_at: now,
                                                      slug: "#{repository.id}.kept")
      end
    end

    it "hides a repository when every other member already owns one with that title" do
      repository = owned("Lamp", [leaving, partner])
      create(:repository, owner: partner, title: "Lamp").update_columns(deleted: true)
      now = whole_second_now

      travel_to(now) { Repository.release_owned_by!(leaving) }

      expect(stored(repository)).to have_attributes(user_id: leaving.id, deleted: true,
                                                    hidden_reason: "account_deleted", updated_at: now)
    end

    it "leaves repositories the user does not own as they were" do
      elsewhere = create(:repository, owner: partner, users: [partner, leaving])
      elsewhere.update_columns(updated_at: old)

      Repository.release_owned_by!(leaving)

      expect(stored(elsewhere)).to have_attributes(user_id: partner.id, deleted: false, updated_at: old)
    end

    it "drops the cached zips once the surrounding transaction commits" do
      repos = [owned("Lamp", [leaving, partner]), owned("Chair", [leaving])]
      repos.each { |r| cache_zip(r) }

      Repository.transaction do
        Repository.release_owned_by!(leaving)
        expect(repos.map { |r| File.exist?(r.zip_path) }).to eq([true, true])
      end

      expect(repos.map { |r| File.exist?(r.zip_path) }).to eq([false, false])
    end

    it "keeps the cached zip when the transaction is rolled back" do
      repository = owned("Lamp", [leaving])
      cache_zip(repository)

      Repository.transaction do
        Repository.release_owned_by!(leaving)
        raise ActiveRecord::Rollback
      end

      expect(File.exist?(repository.zip_path)).to be(true)
    end
  end

  describe ".restore_hidden_for!",
           mutant_expression: ["Repository.restore_hidden_for!", "Repository.clear_zip_cache_after_commit"] do
    let(:owner) { create(:user, :regular_user) }
    let(:old) { 1.day.ago.change(usec: 0) }

    def reasoned(reason, by: owner)
      create(:repository, owner: by).tap do |r|
        r.update_columns(deleted: true, hidden_reason: Repository.hidden_reasons.fetch(reason), updated_at: old)
      end
    end

    include_context "own zip cache folder"

    def stored(repository) = Repository.unscoped.find(repository.id)

    it "brings back what the account deletion hid and drops its cached zip" do
      repository = reasoned("account_deleted")
      File.write(repository.zip_path, "zip")
      now = whole_second_now

      travel_to(now) { Repository.restore_hidden_for!(owner) }

      expect(stored(repository)).to have_attributes(deleted: false, hidden_reason: nil, updated_at: now)
      expect(File.exist?(repository.zip_path)).to be(false)
    end

    it "leaves every other repository as it was" do
      others = [reasoned("user_deleted"), reasoned("admin_deleted"),
                reasoned("account_deleted", by: create(:user, :regular_user))]
      before = others.map { |r| stored(r).attributes }

      Repository.restore_hidden_for!(owner)

      expect(others.map { |r| stored(r).attributes }).to eq(before)
    end
  end

  describe "#owned_by?" do
    it "counts the owner of a repository that is not saved yet" do
      owner = create(:user, :regular_user)
      expect(Repository.new(owner: owner).owned_by?(owner)).to be(true)
    end

    it "does not count a guest as the owner of a repository that has none" do
      expect(Repository.new.owned_by?(User.new)).to be(false)
    end
  end

  describe "#pword=" do
    it "stores a hash that matches the new password" do
      repository = build(:repository, :private)
      repository.pword = "a new secret"
      expect(repository.password).not_to eq("a new secret")
      expect(BCrypt::Password.new(repository.password)).to eq("a new secret")
    end
  end

  describe "#id_slug" do
    it "is the id and the title in lower case, with punctuation dropped and runs of spaces as one dash" do
      repository = create(:repository, title: "Big  Laser & 3D   Lamp!?")
      expect(repository.id_slug).to eq("#{repository.id}.big-laser-3d-lamp")
    end
  end

  describe "#store_id_slug!" do
    let(:repository) { create(:repository, title: "Laser Lamp") }

    it "stores the slug when it is missing or different, and answers true" do
      [nil, "laser-lamp"].each do |stale|
        repository.update_columns(slug: stale)
        expect(repository.store_id_slug!).to be(true)
        expect(Repository.find(repository.id).slug).to eq("#{repository.id}.laser-lamp")
      end
    end

    it "answers true when the slug is already stored" do
      repository.store_id_slug!
      expect(repository.store_id_slug!).to be(true)
    end
  end

  describe "#zip_path" do
    it "is a file named after the repository in the zip cache folder" do
      repository = build_stubbed(:repository, id: 4321)
      expect(repository.zip_path).to eq(Repository::ZipCache.directory.join("makerepo_4321.zip"))
    end
  end

  describe "#clear_zip_cache" do
    include_context "own zip cache folder"

    let(:repository) { create(:repository) }

    it "removes the cached zip, and a missing one is no error" do
      File.write(repository.zip_path, "zip")
      expect(Rails.error).not_to receive(:report)

      repository.clear_zip_cache
      repository.clear_zip_cache

      expect(File.exist?(repository.zip_path)).to be(false)
    end

    it "reports a zip that cannot be removed as a warning naming the repository" do
      File.write(repository.zip_path, "zip")
      allow(File).to receive(:delete).with(repository.zip_path).and_raise(Errno::EACCES)
      expect(Rails.error).to receive(:report).with(
        an_instance_of(Errno::EACCES), handled: true, severity: :warning,
        context: { source: "repository.clear_zip_cache", repository_id: repository.id }
      )

      repository.clear_zip_cache
    end
  end

  describe "#thumbnail_variant" do
    let(:repository) { create(:repository) }

    it "is the first photo at the named size" do
      create(:photo, repository: repository, position: 5)
      thumbnail = Repository.find(repository.id).thumbnail_variant(:repo_display_wrapper)
      first = repository.photos.reload.first

      expect(thumbnail.blob).to eq(first.image.blob)
      expected = first.image.variant(:repo_display_wrapper).variation.transformations
      expect(thumbnail.variation.transformations).to eq(expected)
    end

    it "is the picture itself for a type that is not resized" do
      repository.photos.first.image.blob.update_columns(content_type: "image/svg+xml")
      thumbnail = Repository.find(repository.id).thumbnail_variant(:repo_display_wrapper)
      expect(thumbnail).to be_a(ActiveStorage::Attached::One)
    end

    it "is nothing without photos" do
      expect(Repository.new.thumbnail_variant(:repo_display_wrapper)).to be_nil
    end
  end

  describe "#addressed_as?" do
    let(:owner) { create(:user, :regular_user, username: "addressowner") }
    let(:repository) { create(:repository, owner:) }

    it "is true for the owner's username in any case, and for no other" do
      expect(%w[addressowner AddressOwner].map { |name| repository.addressed_as?(name) }).to eq([true, true])
      expect(["somebody", nil, Repository::OWNERLESS_ADDRESS_NAME].map { |name| repository.addressed_as?(name) })
        .to eq([false, false, false])
    end

    it "takes the ownerless name once the owner is gone, not the old one" do
      owner.update_columns(deleted: true)
      found = Repository.find(repository.id)

      expect(found.addressed_as?(Repository::OWNERLESS_ADDRESS_NAME)).to be(true)
      expect(found.addressed_as?("addressowner")).to be(false)
    end
  end
end
