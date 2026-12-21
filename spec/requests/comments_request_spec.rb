# frozen_string_literal: true

require "rails_helper"

# Chunk 16: CommentsController (repository comments + up/down votes).
#
# Gates: `signed_in` on every action; create/vote also run the private-repository
# password gate; destroy is author-or-admin only.
RSpec.describe "Comments (HTTP contract)",
  type: :request,
  mutant_expression: [
    "CommentsController*",
    "RepositoriesController*",
  ] do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:author) { create(:user, :regular_user) }
  let(:voter) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, title: "Talky", users: [owner]) }
  let(:anchor_path) { repository_path(owner.username, repo.id, anchor: "repo-comments") }

  def post_comment(content, repository: repo)
    post comments_create_path(repository.id), params: { content: content }
  end

  def vote(comment, downvote: nil, repository: repo)
    post comments_vote_path(repository.id),
         params: { comment_id: comment.id, downvote: downvote }.compact
  end

  describe "POST create", mutant_expression: "CommentsController#create" do
    it "sends a guest to login and persists nothing" do
      expect { post_comment("hi") }.not_to change(Comment, :count)
      expect(response).to redirect_to(login_path)
    end

    it "persists the comment under the current user and redirects to the repo comments anchor" do
      content_login!(author)
      expect { post_comment("Nice work") }.to change(Comment, :count).by(1)
      c = Comment.last
      expect([c.content, c.user_id, c.username, c.repository_id, c.upvote])
        .to eq(["Nice work", author.id, author.username, repo.id, 0])
      expect(response).to redirect_to(anchor_path)
      expect(flash[:notice]).to eq("The comment was successfully posted.")
    end

    it "ignores a user_id / username param (only :content is permitted)" do
      content_login!(author)
      post comments_create_path(repo.id), params: { content: "x", user_id: owner.id, username: "admin" }
      expect(Comment.last.user_id).to eq(author.id)
      expect(Comment.last.username).to eq(author.username)
    end

    it "rejects blank and 1001-character comments with the length alert" do
      content_login!(author)
      [" ", "a" * 1001].each do |bad|
        expect { post_comment(bad) }.not_to change(Comment, :count)
        expect(response).to redirect_to(anchor_path)
        expect(flash[:alert]).to start_with("The comment was not posted. ")
      end
      expect { post_comment("a" * 1000) }.to change(Comment, :count).by(1)
    end

    it "stores markup verbatim (escaping is a view concern, see the show spec)" do
      content_login!(author)
      post_comment("<script>alert(1)</script>")
      expect(Comment.last.content).to eq("<script>alert(1)</script>")
      get repository_path(owner.username, repo.id)
      expect(response.body).not_to include("<script>alert(1)</script>")
    end

    context "on a private repository" do
      let!(:secret) { create(:repository, :private, owner: owner, title: "Hush", users: [owner]) }

      it "refuses a signed-in user who has not entered the password" do
        content_login!(author)
        expect { post_comment("peek", repository: secret) }.not_to change(Comment, :count)
        # create runs the shared private-repository gate; the redirect uses the caller's own username, not the owner's
        expect(response).to redirect_to(password_entry_repository_path(author.username, secret.id))
      end

      it "lets the owner, a collaborator, staff and admin comment" do
        collaborator = create(:user, :regular_user)
        secret.users << collaborator
        [owner, collaborator].each do |u|
          content_login!(u)
          expect { post_comment("ok", repository: secret) }.to change(Comment, :count).by(1)
        end
        %i[staff admin].each do |role|
          content_sign_in_as(role)
          expect { post_comment("ok", repository: secret) }.to change(Comment, :count).by(1)
        end
      end

      it "lets a user who passed the password comment" do
        secret.update_columns(password: BCrypt::Password.create("open-sesame"))
        content_login!(author)
        post pass_authenticate_repository_path(owner.username, secret.id), params: { password: "open-sesame" }
        expect { post_comment("ok", repository: secret) }.to change(Comment, :count).by(1)
      end
    end

    it "404s for an unknown or soft-deleted repository" do
      content_login!(author)
      repo.update_columns(deleted: true)
      post_comment("hi")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "DELETE destroy", mutant_expression: "CommentsController#destroy" do
    let!(:comment) { create(:comment, repository: repo, user: author, username: author.username) }

    it "sends a guest to login and keeps the comment" do
      expect { delete comments_destroy_path(comment.id) }.not_to change(Comment, :count)
      expect(response).to have_http_status(:found)
      expect(response.location).to include("/login")
    end

    it "refuses another regular user with a message naming who can delete, comment kept" do
      content_login!(voter)
      expect { delete comments_destroy_path(comment.id) }.not_to change(Comment, :count)
      expect(flash[:alert]).to eq("Only the author of a comment or an admin can delete it.")
      expect(response).to redirect_to(repository_path(owner.username, repo.id))
    end

    it "deletes the author's comment on a deleted repository and sends them home" do
      repo.update_columns(deleted: true)
      content_login!(author)
      expect { delete comments_destroy_path(comment.id) }.to change(Comment, :count).by(-1)
      expect(response).to redirect_to(root_path)
    end

    it "refuses the repository owner (not the author) and staff" do
      content_login!(owner)
      expect { delete comments_destroy_path(comment.id) }.not_to change(Comment, :count)
      content_sign_in_as(:staff)
      expect { delete comments_destroy_path(comment.id) }.not_to change(Comment, :count)
    end

    it "lets the author delete (and cascades its votes)" do
      create(:upvote, comment: comment, user: voter)
      content_login!(author)
      expect { delete comments_destroy_path(comment.id) }
        .to change(Comment, :count).by(-1).and change(Upvote, :count).by(-1)
      expect(flash[:notice]).to eq("Comment deleted succesfully")
    end

    it "lets an admin delete anyone's comment" do
      content_sign_in_as(:admin)
      expect { delete comments_destroy_path(comment.id) }.to change(Comment, :count).by(-1)
    end

    it "answers 404 for an unknown comment" do
      content_login!(author)
      delete comments_destroy_path(0)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST vote", mutant_expression: "CommentsController#vote" do
    let!(:comment) { create(:comment, repository: repo, user: author, username: author.username) }

    it "sends a guest to login and records nothing" do
      expect { vote(comment) }.not_to change(Upvote, :count)
      expect(response.location).to include("/login")
    end

    it "upvote: +1 on the comment counter, +2 reputation for the author, notice, redirect" do
      content_login!(voter)
      expect { vote(comment) }.to change(Upvote, :count).by(1)
      expect(comment.reload.upvote).to eq(1)
      expect(author.reload.reputation).to eq(2)
      expect(flash[:notice]).to eq("Successfully upvoted comment")
      expect(response).to redirect_to(repository_path(owner.username, repo.id, anchor: "repo-comments"))
    end

    it "counts a vote once when the same user's vote lands between the check and the insert" do
      content_login!(voter)
      vote(comment)
      allow_any_instance_of(User).to receive(:upvotes).and_wrap_original do |original|
        relation = original.call
        allow(relation).to receive(:find_by).and_return(nil)
        relation
      end

      expect { vote(comment) }.not_to change(Upvote, :count)

      expect(response).to redirect_to(anchor_path)
      expect(comment.reload.upvote).to eq(1)
      expect(author.reload.reputation).to eq(2)
    end

    it "changes no reputation when a simultaneous request already switched or removed the vote" do
      content_login!(voter)
      vote(comment)
      reputation = author.reload.reputation
      allow(Upvote).to receive(:switch).and_return(false)
      allow(Upvote).to receive(:retract).and_return(false)

      vote(comment, downvote: "t")
      vote(comment)

      expect(response).to redirect_to(anchor_path)
      expect(author.reload.reputation).to eq(reputation)
    end

    it "stores no vote and no count when the author's reputation cannot be written" do
      content_login!(voter)
      allow(User).to receive(:update_counters).and_raise(ActiveRecord::StatementInvalid)
      expect { vote(comment) }.not_to change(Upvote, :count)
      expect(response).to have_http_status(:internal_server_error)
      expect(comment.reload.upvote).to eq(0)
    end

    it "downvote: -1 counter, -2 reputation" do
      content_login!(voter)
      vote(comment, downvote: "t")
      expect(comment.reload.upvote).to eq(-1)
      expect(author.reload.reputation).to eq(-2)
      expect(Upvote.last.downvote).to be(true)
      expect(flash[:notice]).to eq("Successfully downvoted comment")
    end

    it "voting the same way twice toggles the vote off, reversing counter and reputation" do
      content_login!(voter)
      vote(comment)
      expect { vote(comment) }.to change(Upvote, :count).by(-1)
      expect(comment.reload.upvote).to eq(0)
      expect(author.reload.reputation).to eq(0)
      expect(flash[:notice]).to eq("Successfully removed upvote")
    end

    it "flipping upvote to downvote swings the counter by 2 and the reputation by 4" do
      content_login!(voter)
      vote(comment)
      vote(comment, downvote: "t")
      expect(comment.reload.upvote).to eq(-1)
      expect(author.reload.reputation).to eq(-2)
      expect(Upvote.where(comment: comment, user: voter).count).to eq(1)
    end

    it "flipping a downvote to an upvote swings the counter by 2 and the reputation by 4" do
      content_login!(voter)
      vote(comment, downvote: "t")
      vote(comment)
      expect(comment.reload.upvote).to eq(1)
      expect(author.reload.reputation).to eq(2)
    end

    it "removing a downvote restores counter and reputation" do
      content_login!(voter)
      vote(comment, downvote: "t")
      vote(comment, downvote: "t")
      expect(flash[:notice]).to eq("Successfully removed downvote")
      expect(comment.reload.upvote).to eq(0)
      expect(author.reload.reputation).to eq(0)
    end

    it "anything other than downvote=t counts as an upvote" do
      content_login!(voter)
      vote(comment, downvote: "true")
      expect(Upvote.last.downvote).to be(false)
    end

    it "refuses a vote by the comment's author" do
      content_login!(author)
      expect { vote(comment) }.not_to change(Upvote, :count)
      expect(flash[:alert]).to eq("You cannot vote on your own comment")
      expect(comment.reload.upvote).to eq(0)
      expect(author.reload.reputation).to eq(0)
    end

    it "404s for a comment_id from a different repository than the :id segment" do
      other = create(:repository, owner: owner, title: "Other", users: [owner])
      content_login!(voter)
      # the comment is looked up through the repository in the URL
      expect { post comments_vote_path(other.id), params: { comment_id: comment.id } }
        .not_to change(Upvote, :count)
      expect(response).to have_http_status(:not_found)
      expect(comment.reload.upvote).to eq(0)
    end

    it "refuses to vote on a private repository's comment without the password" do
      secret = create(:repository, :private, owner: owner, title: "Hush", users: [owner])
      secret_comment = create(:comment, repository: secret, user: author, username: author.username)
      content_login!(voter)
      expect { vote(secret_comment, repository: secret) }.not_to change(Upvote, :count)
      expect(response).to redirect_to(password_entry_repository_path(voter.username, secret.id))
      content_login!(owner)
      expect { vote(secret_comment, repository: secret) }.to change(Upvote, :count).by(1)
    end

    it "404s for an unknown comment or repository" do
      content_login!(voter)
      post comments_vote_path(repo.id), params: { comment_id: 0 }
      expect(response).to have_http_status(:not_found)
      post comments_vote_path(0), params: { comment_id: comment.id }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "comments on the repository page", mutant_expression: "RepositoriesController#show" do
    # N+1 pinned
    it "orders by score by default and by recency with comment_filter=newest; 5 per page" do
      create(:comment, repository: repo, user: author, content: "LOWCOMMENT", upvote: 0, created_at: 1.day.ago)
      create(:comment, repository: repo, user: author, content: "HIGHCOMMENT", upvote: 9, created_at: 2.days.ago)
      get repository_path(owner.username, repo.id)
      expect(response.body.index("HIGHCOMMENT")).to be < response.body.index("LOWCOMMENT")
      get repository_path(owner.username, repo.id, comment_filter: "newest")
      expect(response.body.index("LOWCOMMENT")).to be < response.body.index("HIGHCOMMENT")
      6.times { |i| create(:comment, repository: repo, user: author, content: "FILLER#{i}", upvote: 5) }
      get repository_path(owner.username, repo.id)
      expect(response.body.scan(/FILLER\d|HIGHCOMMENT|LOWCOMMENT/).size).to eq(5)
    end
  end
end
