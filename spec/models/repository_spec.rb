# frozen_string_literal: true

require "rails_helper"
include BCrypt

RSpec.describe Repository, type: :model do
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

  describe "#scopes" do
    context "#between_dates_picked" do
      it "should return one" do
        create(:repository, created_at: "2017-07-07 19:15:39.406247")
        start_date = DateTime.new(2016, 2, 3, 4, 5, 6)
        end_date = DateTime.new(2018, 2, 3, 4, 5, 6)
        expect(
          Repository.between_dates_picked(start_date, end_date).count
        ).to eq(1)
      end

      it "should return zero" do
        create(:repository, created_at: "2020-07-07 19:15:39.406247")
        start_date = DateTime.new(2019, 2, 3, 4, 5, 6)
        end_date = DateTime.new(2020, 2, 3, 4, 5, 6)
        expect(
          Repository.between_dates_picked(start_date, end_date).count
        ).to eq(0)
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

    context "#authenticate" do
      let!(:private_repo) { create(:repository, :private) }

      it "should return nothing" do
        expect(
          Repository.authenticate(private_repo.id, "somethingelse")
        ).to be_falsey
      end

      it "should return the user" do
        expect(Repository.authenticate(private_repo.id, "abc")).to be_truthy
      end
    end

    context "#pword=" do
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
end
