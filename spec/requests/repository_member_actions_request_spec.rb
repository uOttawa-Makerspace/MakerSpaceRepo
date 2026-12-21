# frozen_string_literal: true

require "rails_helper"

# Where the member actions on the repository page (add, remove, transfer ownership, link a project
# proposal) send the user back to, what they report, and what they store.
RSpec.describe "Repository member actions", type: :request, mutant_expression: "RepositoriesController*" do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:newbie) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, title: "Laser Lamp", users: [owner]) }
  # Saving a repository stores its slug with the id in front, so the address is read back after the action.
  def repo_page = repository_path(owner.username, repo.reload.slug)

  before { content_login!(owner) }

  # A repository stored before its title was required, so saving it again is refused.
  def make_repository_unsavable
    repo.update_columns(title: "")
  end

  describe "PATCH add_member", mutant_expression: "RepositoriesController#add_member" do
    def add_member(**params)
      patch add_member_repositories_path(owner.username),
            params: { repo_owner: { repository_id: repo.id, **params } }
    end

    it "adds the user and sends the owner back to the repository page" do
      add_member(owner_username: newbie.username)
      expect(response).to redirect_to(repo_page)
      expect(flash[:notice]).to eq("This user was added to your repository.")
      expect(repo.reload.users).to contain_exactly(owner, newbie)
    end

    it "sends the owner back to the repository page when the user is unknown" do
      add_member(owner_username: "nobody-by-this-name")
      expect(response).to redirect_to(repo_page)
      expect(flash[:alert]).to eq("Couldn't find user, please try again.")
    end

    it "sends the owner back to the repository page when the user is already a member" do
      add_member(owner_username: owner.username)
      expect(response).to redirect_to(repo_page)
      expect(flash[:alert]).to eq("This user is already a member of your repository.")
    end

    it "reports why when the repository cannot be saved" do
      make_repository_unsavable
      add_member(owner_username: newbie.username)
      expect(response).to redirect_to(repo_page)
      expect(flash[:alert]).to eq("The user was not added to the repository. Title Project title is required.")
      expect(repo.reload.users).to eq([owner])
    end

    it "treats a form sent without a username as an unknown user" do
      add_member
      expect(response).to redirect_to(repo_page)
      expect(flash[:alert]).to eq("Couldn't find user, please try again.")
      expect(repo.reload.users).to eq([owner])
    end
  end

  describe "PATCH remove_member", mutant_expression: "RepositoriesController#remove_member" do
    def remove_member(**params)
      patch remove_member_repositories_path(owner.username),
            params: { repo_owner: { repository_id: repo.id, **params } }
    end

    it "removes the member and sends the owner back to the repository page" do
      repo.users << newbie
      remove_member(owner_id: newbie.id)
      expect(response).to redirect_to(repo_page)
      expect(repo.reload.users).to eq([owner])
    end

    it "treats a form sent without a member as an unknown user" do
      repo.users << newbie
      remove_member
      expect(response).to redirect_to(repo_page)
      expect(flash[:alert]).to eq("Couldn't find user, please try again.")
      expect(repo.reload.users).to contain_exactly(owner, newbie)
    end
  end

  describe "PATCH transfer_owner", mutant_expression: "RepositoriesController#transfer_owner" do
    before { repo.users << newbie }

    def transfer(**params)
      patch transfer_owner_repositories_path(owner.username),
            params: { repo_owner: { repository_id: repo.id, **params } }
    end

    it "hands the repository to the member and sends the user to its address under the new owner" do
      transfer(owner_id: newbie.id)
      expect(response).to redirect_to(repository_path(newbie.username, repo.reload.slug))
      expect(repo.reload.user_id).to eq(newbie.id)
    end

    it "lets an admin hand someone else's repository to one of its members" do
      content_sign_in_as(:admin)
      transfer(owner_id: newbie.id)
      expect(flash[:notice]).to eq("Repository ownership was successfully transferred.")
      expect(repo.reload.user_id).to eq(newbie.id)
    end

    it "treats a form sent without a member as an unknown user" do
      transfer
      expect(response).to redirect_to(repo_page)
      expect(flash[:alert]).to eq("Couldn't find user, please try again.")
      expect(repo.reload.user_id).to eq(owner.id)
    end

    # The same refusal as the other member actions give a form missing its fields.
    it "refuses a form that names no repository" do
      patch transfer_owner_repositories_path(owner.username), params: { repo_owner: { owner_id: newbie.id } }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert])
        .to eq("The form is missing required information (repo_owner). Reload the page and try again.")
      expect(repo.reload.user_id).to eq(owner.id)
    end

    it "refuses a request sent without the form" do
      patch transfer_owner_repositories_path(owner.username)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert])
        .to eq("The form is missing required information (repo_owner). Reload the page and try again.")
      expect(repo.reload.user_id).to eq(owner.id)
    end

    it "reports why when the repository cannot be saved" do
      make_repository_unsavable
      transfer(owner_id: newbie.id)
      expect(flash[:alert])
        .to eq("The ownership of the repository was not transferred. Title Project title is required.")
      expect(repo.reload.user_id).to eq(owner.id)
    end
  end

  describe "PATCH link_to_pp", mutant_expression: "RepositoriesController#link_to_pp" do
    let!(:approved) { create(:project_proposal, :approved) }

    def link(**params)
      patch link_to_pp_repositories_path(owner.username),
            params: { repo: { repository_id: repo.id, **params } }
    end

    it "links the approved proposal and sends the user back to the repository page" do
      link(project_proposal_id: approved.id)
      expect(response).to redirect_to(repo_page)
      expect(repo.reload.project_proposal_id).to eq(approved.id)
    end

    it "refuses a proposal that is not approved while others are, and sends the user back" do
      pending_proposal = create(:project_proposal, :not_approved)
      link(project_proposal_id: pending_proposal.id)
      expect(response).to redirect_to(repo_page)
      expect(flash[:alert]).to eq("Only an approved Project Proposal can be linked.")
      expect(repo.reload.project_proposal_id).to be_nil
    end

    it "unlinks the proposal when none is chosen" do
      repo.update!(project_proposal: approved)
      link(project_proposal_id: "")
      expect(response).to redirect_to(repo_page)
      expect(flash[:notice]).to eq("This Repository was linked to the selected Project Proposal")
      expect(repo.reload.project_proposal_id).to be_nil
    end

    it "unlinks the proposal when the form sends no proposal at all" do
      repo.update!(project_proposal: approved)
      link
      expect(repo.reload.project_proposal_id).to be_nil
    end

    it "reports why when the repository cannot be saved" do
      make_repository_unsavable
      link(project_proposal_id: approved.id)
      expect(flash[:alert])
        .to eq("The project was not linked to the project proposal. Title Project title is required.")
      expect(repo.reload.project_proposal_id).to be_nil
    end
  end
end
