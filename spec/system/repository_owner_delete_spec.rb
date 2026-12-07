# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Owner deletes their repository", type: :system do
  let(:owner) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, title: "Desk Lamp", users: [owner]) }

  before { log_in_as(owner, to: repository_path(owner.username, repo.slug)) }

  it "hides the repository after the owner confirms, and lands on their profile" do
    accept_confirm_click("Delete")
    expect_flash("Repository has been successfully deleted.")
    expect(page).to have_current_path(user_path(owner.username))
    expect(Repository.unscoped.find(repo.id)).to have_attributes(deleted: true, hidden_reason: "user_deleted")
  end
end
