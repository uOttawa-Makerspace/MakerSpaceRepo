# frozen_string_literal: true

require "rails_helper"

# A session that still holds the plain list of ids kept before RepositoryUnlocks.
RSpec.describe RepositoriesController, type: :controller do
  let(:owner) { create(:user, :regular_user) }
  let!(:secret) { create(:repository, :private, owner: owner, users: [owner]) }

  it "asks for the password again and drops the list" do
    session[:authorized_repo_ids] = [secret.id]
    get :show, params: { user_username: owner.username, id: secret.id }

    expect(response).to redirect_to(password_entry_repository_path(owner.username, secret.id))
    expect(session.to_hash).not_to have_key("authorized_repo_ids")
  end
end
