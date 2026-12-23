# frozen_string_literal: true

require "rails_helper"

# What the shared private-repository helpers of SessionsController answer for a repository that is not locked, and
# which username they put in a refusal redirect. The locked repository's redirects are in
# locked_repository_redirects_request_spec.rb.
RSpec.describe "Shared repository gate helpers", type: :request,
  mutant_expression: ["SessionsController#denial_username", "SessionsController#denial_address",
                      "SessionsController#open_to_caller?", "SessionsController#ensure_repository_unlocked",
                      "SessionsController#repository_unlocked?"] do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user, username: "quillowner") }
  let(:stranger) { create(:user, :regular_user, username: "wanderer") }
  let!(:open_repo) { create(:repository, owner: owner, title: "Open Plans", users: [owner]) }
  let!(:secret) { create(:repository, :private, owner: owner, title: "Hidden Plans", users: [owner]) }

  before { secret.update_columns(password: BCrypt::Password.create("open-sesame")) }

  describe "a public repository" do
    it "sends a stranger refused an edit to the owner's address, whatever username the request used" do
      content_login!(stranger)
      patch repository_path("someone-else", open_repo.slug), params: { repository: { title: "Renamed" } }
      expect(response).to redirect_to(repository_path(owner.username, open_repo.slug))
      expect(open_repo.reload.title).to eq("Open Plans")
    end

    it "lets a stranger comment on it" do
      content_login!(stranger)
      expect { post comments_create_path(open_repo.id), params: { content: "Nice work" } }
        .to change { open_repo.comments.where(username: "wanderer", content: "Nice work").count }.from(0).to(1)
    end

    it "lets a stranger like it" do
      content_login!(stranger)
      expect { post add_like_repository_path(owner.username, open_repo.id) }
        .to change { open_repo.likes.where(user_id: stranger.id).count }.from(0).to(1)
    end
  end

  describe "a locked private repository" do
    it "falls back to the caller's own username when the request's username is blank" do
      content_login!(stranger)
      post comments_create_path(secret.id, user_username: ""), params: { content: "peek" }
      expect(response).to redirect_to(password_entry_repository_path(stranger.username, secret.id))
    end

    it "lets a member in without the password" do
      member = create(:user, :regular_user, username: "teammate")
      secret.users << member
      content_login!(member)
      expect { post comments_create_path(secret.id), params: { content: "hello" } }
        .to change { secret.comments.where(username: "teammate").count }.from(0).to(1)
    end

    it "lets staff in without the password" do
      staff = create(:user, :staff, username: "staffer")
      content_login!(staff)
      expect { post comments_create_path(secret.id), params: { content: "hello" } }
        .to change { secret.comments.where(username: "staffer").count }.from(0).to(1)
    end

    it "lets a stranger in once they entered the password" do
      content_login!(stranger)
      post pass_authenticate_repository_path(owner.username, secret.id), params: { password: "open-sesame" }
      expect { post comments_create_path(secret.id), params: { content: "hello" } }
        .to change { secret.comments.where(username: "wanderer").count }.from(0).to(1)
    end

    it "still turns the stranger away from another private repository after entering one password" do
      other_secret = create(:repository, :private, owner: owner, title: "Other Plans", users: [owner])
      content_login!(stranger)
      post pass_authenticate_repository_path(owner.username, secret.id), params: { password: "open-sesame" }
      expect { post comments_create_path(secret.id), params: { content: "hello" } }
        .to change { secret.comments.where(username: "wanderer").count }.from(0).to(1)
      post comments_create_path(other_secret.id), params: { content: "hello" }
      expect(response).to redirect_to(password_entry_repository_path(stranger.username, other_secret.id))
    end
  end
end
