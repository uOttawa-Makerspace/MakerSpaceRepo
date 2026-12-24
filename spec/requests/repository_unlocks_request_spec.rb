# frozen_string_literal: true

require "rails_helper"

# A private project's password, once typed, opens it for that session: on its page, its downloads, comments, likes
# and makes, on the likes list and on a linked proposal.
RSpec.describe "A private project's typed password", type: :request,
  mutant_expression: ["RepositoryUnlocks*", "SessionsController#repository_unlocked?",
                      "RepositoriesController#pass_authenticate", "UsersController#likes"] do
  include ContentSpecHelpers

  let(:password) { "open-sesame" }
  let(:owner) { create(:user, :regular_user, username: "quillowner") }
  let(:visitor) { create(:user, :regular_user, username: "wanderer") }
  let(:proposal) { create(:project_proposal, :approved, user: owner) }
  let!(:secret) do
    create(:repository, :private, owner: owner, users: [owner], title: "Quiet Plans", project_proposal_id: proposal.id)
  end
  let!(:comment) { create(:comment, repository: secret, user: owner, username: owner.username) }
  let(:cache_dir) { Pathname(Dir.mktmpdir("repository_zips")) }

  before do
    secret.update_columns(password: BCrypt::Password.create(password))
    secret.store_id_slug!
    RepoFile.create!(repository: secret, file: content_named_upload("plan.txt", content: "data"))
    allow(Repository::ZipCache).to receive(:directory).and_return(cache_dir)
  end

  after { FileUtils.rm_rf(cache_dir.to_s) }

  def type_password(repository = secret, words: password)
    post pass_authenticate_repository_path(owner.username, repository.id), params: { password: words }
  end

  def locked_redirect?
    response.redirect? && response.location.include?("/password_entry")
  end

  def page_open?(repository = secret)
    get repository_path(owner.username, repository.id)
    !locked_redirect?
  end

  def proposal_lists_it?
    get project_proposal_path(proposal)
    response.body.include?("Quiet Plans")
  end

  # What a signed-in visitor can reach, by name.
  def reachable
    {
      page: page_open?,
      download: download_open?,
      comment: comment_open?,
      vote: vote_open?,
      like: like_open?,
      make: make_open?,
      likes_list: likes_list_shows_it?,
      proposal: proposal_lists_it?
    }
  end

  def download_open?
    get download_files_repositories_path(owner.username, secret.id)
    response.media_type == "application/zip"
  end

  def comment_open?
    post comments_create_path(secret.id), params: { content: "hello" }
    !locked_redirect?
  end

  def vote_open?
    post comments_vote_path(secret.id), params: { comment_id: comment.id }
    !locked_redirect?
  end

  def like_open?
    post add_like_repository_path(owner.username, secret.id)
    !locked_redirect?
  end

  def make_open?
    get makes_new_path(owner.username, secret.id)
    !locked_redirect?
  end

  def likes_list_shows_it?
    Like.find_or_create_by!(user_id: visitor.id, repository_id: secret.id)
    get likes_user_path(visitor.username)
    Nokogiri::HTML(response.body).css("#repositories-container .card").text.include?("Quiet Plans")
  end

  def all_reachable = %i[page download comment vote like make likes_list proposal].index_with(true)

  def none_reachable = all_reachable.transform_values { false }

  describe "while the password stays the same" do
    it "opens the page and the linked project to a guest" do
      type_password
      expect([page_open?, proposal_lists_it?]).to eq([true, true])
    end

    it "opens everything to a signed-in visitor" do
      content_login!(visitor)
      type_password
      expect(reachable).to eq(all_reachable)
    end

    it "keeps the project open when the guest then signs in" do
      type_password
      content_login!(visitor)
      expect(page_open?).to be(true)
    end

    it "keeps the project open when the same member signs in again" do
      content_login!(visitor)
      type_password
      content_login!(visitor)
      expect(page_open?).to be(true)
    end

    it "starts a new list of opened projects when another member signs in" do
      content_login!(visitor)
      type_password
      content_login!(create(:user, :regular_user))
      expect(page_open?).to be(false)
    end

    it "closes the project when the visitor signs out" do
      content_login!(visitor)
      type_password
      delete perform_logout_path
      expect(page_open?).to be(false)
    end

    it "holds many opened projects in the session cookie, keeping the latest ones" do
      others = Array.new(RepositoryUnlocks::LIMIT) do |number|
        create(:repository, :private, owner: owner, users: [owner], title: "Shelf #{number}")
      end
      content_login!(visitor)
      type_password
      others.each { |repository| type_password(repository, words: "abc") }

      expect([page_open?(others.first), page_open?(others.last), page_open?]).to eq([true, true, false])
    end

    it "keeps a project typed again among the latest ones" do
      others = Array.new(RepositoryUnlocks::LIMIT) do |number|
        create(:repository, :private, owner: owner, users: [owner], title: "Shelf #{number}")
      end
      content_login!(visitor)
      type_password
      others.first(RepositoryUnlocks::LIMIT - 1).each { |repository| type_password(repository, words: "abc") }
      type_password
      type_password(others.last, words: "abc")

      expect([page_open?, page_open?(others.first)]).to eq([true, false])
    end
  end

  describe "after the password was changed" do
    before { content_login!(visitor) }

    def change_password(words)
      secret.update_columns(password: BCrypt::Password.create(words))
    end

    it "asks a signed-in visitor again everywhere" do
      type_password
      change_password("new-words")
      expect(reachable).to eq(none_reachable)
    end

    it "asks a guest again" do
      delete perform_logout_path
      type_password
      change_password("new-words")
      expect([page_open?, proposal_lists_it?]).to eq([false, false])
    end

    it "asks again when the same words are typed anew by the owner" do
      type_password
      change_password(password)
      expect(page_open?).to be(false)
    end

    it "opens again with the new password" do
      type_password
      change_password("new-words")
      type_password(words: "new-words")
      expect(reachable).to eq(all_reachable)
    end

    it "never opens a private project that has no password" do
      type_password
      secret.update_columns(password: nil)
      expect(reachable).to eq(none_reachable)
    end

    it "still lets the owner, a member of the project and staff in" do
      member = create(:user, :regular_user)
      secret.users << member
      change_password("new-words")
      [owner, member, create(:user, :staff)].each do |person|
        content_login!(person)
        expect([page_open?, download_open?, comment_open?, proposal_lists_it?]).to all(be(true))
      end
    end
  end

  describe "the owner's edit form" do
    before { type_password }

    # The owner works in a browser of their own.
    def owner_saves(share_type, words = "")
      browser = open_session
      browser.post login_authentication_path,
                   params: { username_email: owner.username, password: ContentSpecHelpers::CONTENT_PASSWORD }
      browser.patch repository_path(owner.username, secret.slug),
                    params: { password: [words], repository: { title: "Quiet Plans", share_type: share_type } }
      expect(browser.flash[:notice]).to eq("Project updated successfully!")
    end

    it "asks again after a new password is saved" do
      owner_saves("private", "new-words")
      expect(page_open?).to be(false)
    end

    it "asks again after the project was public and is private again with the same words" do
      owner_saves("public")
      owner_saves("private", password)
      expect(page_open?).to be(false)
    end

    it "keeps the project open after a save that leaves the password box empty" do
      owner_saves("private")
      expect(page_open?).to be(true)
    end
  end
end
