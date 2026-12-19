# frozen_string_literal: true

require "rails_helper"

# What the repository page shows a signed-in user about their own likes and votes, what a refused
# visitor is left with, and which address a like, the password form and a download send them to.
RSpec.describe "Repository page details", type: :request, mutant_expression: "RepositoriesController*" do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:visitor) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, title: "Laser Lamp", users: [owner]) }

  def document
    Nokogiri::HTML(response.body)
  end

  describe "GET show", mutant_expression: "RepositoriesController#show" do
    it "shows the like button as not liked to a user who has not liked the repository" do
      Like.create!(repository: repo, user: create(:user, :regular_user))
      content_login!(visitor)
      get repository_path(owner.username, repo.slug)
      expect(document.at_css("span.like")).to be_present
      expect(document.at_css("span.like.liked")).to be_nil
    end

    it "highlights only the votes the signed-in user cast on each comment" do
      upvoted = create(:comment, repository: repo, upvote: 3)
      downvoted = create(:comment, repository: repo, upvote: 2)
      untouched = create(:comment, repository: repo, upvote: 1)
      create(:upvote, user: visitor, comment: upvoted, downvote: false)
      create(:upvote, user: visitor, comment: downvoted, downvote: true)
      create(:upvote, user: owner, comment: untouched, downvote: false)
      content_login!(visitor)

      get repository_path(owner.username, repo.slug)

      voted = document.css("#comment-container .comment-upvote").map do |votes|
        votes.css("button").map { |button| button["class"].split.include?("voted") }
      end
      expect(voted).to eq([[true, false], [false, true], [false, false]])
      expect(document.css("#comment-container .comment-upvote button[style]")).to be_empty
    end

    it "leaves a guest turned away from a private repository without it in the recently viewed list" do
      secret = create(:repository, :private, owner: owner, title: "Secret", users: [owner])
      get repository_path(owner.username, secret.slug)
      expect(response).to redirect_to(password_entry_repository_path(owner.username, secret.id))
      expect(response.cookies["recently_viewed"]).to be_nil
    end
  end

  describe "GET edit", mutant_expression: "RepositoriesController#edit" do
    # Bullet refuses a query per photo under CI=1, so loading them one by one answers 500.
    it "renders the edit form with every photo of a repository that has several" do
      create(:photo, repository: repo)
      create(:photo, repository: repo)
      content_login!(owner)
      get edit_repository_path(owner.username, repo.slug)
      expect(response).to have_http_status(:ok)
      expect(document.css(".file-upload-item-preview img").size).to eq(3)
    end
  end

  describe "POST add_like", mutant_expression: "RepositoriesController#add_like" do
    it "sends a user who liked through the numeric address back to the repository's own address" do
      content_login!(visitor)
      post add_like_repository_path(owner.username, repo.id)
      expect(response).to redirect_to(repository_path(owner.username, repo.slug))
      expect(repo.reload.like).to eq(1)
    end

    it "sends a member refused through the numeric address back to the repository's own address" do
      content_login!(owner)
      post add_like_repository_path(owner.username, repo.id)
      expect(response).to redirect_to(repository_path(owner.username, repo.slug))
      expect(flash[:alert]).to eq("You cannot like a project you are a member of")
    end
  end

  describe "the password form", mutant_expression: "RepositoriesController#password_entry" do
    it "sends a visitor of a public repository's password form at its slug address to the numeric address" do
      get password_entry_repository_path(owner.username, repo.slug)
      expect(response).to redirect_to(repository_path(owner.username, repo.id))
    end
  end

  describe "entering the password", mutant_expression: "RepositoriesController#pass_authenticate" do
    let!(:secret) { create(:repository, :private, owner: owner, title: "Secret", users: [owner]) }

    before { content_login!(visitor) }

    it "sends a wrong password entered at the slug address back to the form at the numeric address" do
      post pass_authenticate_repository_path(owner.username, secret.slug), params: { password: "wrong" }
      expect(response).to redirect_to(password_entry_repository_path(owner.username, secret.id))
    end

    it "refuses every password for a private repository stored with an empty password" do
      secret.update_columns(password: "")
      post pass_authenticate_repository_path(owner.username, secret.id), params: { password: "" }
      expect(response).to redirect_to(password_entry_repository_path(owner.username, secret.id))
      expect(flash[:alert]).to eq("Incorrect password. Try again!")
    end

    it "treats a form sent without a password as a wrong password" do
      post pass_authenticate_repository_path(owner.username, secret.id)
      expect(response).to redirect_to(password_entry_repository_path(owner.username, secret.id))
      expect(flash[:alert]).to eq("Incorrect password. Try again!")
    end
  end

  describe "downloading", mutant_expression: "RepositoriesController#download_files" do
    it "sends a signed-in visitor of a locked private repository at its slug address to the password form" do
      secret = create(:repository, :private, owner: owner, title: "Secret", users: [owner])
      content_login!(visitor)
      get download_files_repositories_path(owner.username, secret.slug)
      expect(response).to redirect_to(password_entry_repository_path(owner.username, secret.id))
      expect(flash[:alert]).to eq("Password required")
    end
  end
end
