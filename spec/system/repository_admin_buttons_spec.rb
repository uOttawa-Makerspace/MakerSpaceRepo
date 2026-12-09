# frozen_string_literal: true

require "rails_helper"

# The admin Feature and Delete buttons on a repository page, clicked in a browser.
RSpec.describe "Admin buttons on the repository page in the browser", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }
  let(:owner) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, title: "Laser Lamp", users: [owner]) }

  # Opened by the stored "<id>.<title>" address, as the create action leaves it.
  before do
    repo.store_id_slug!
    log_in_as(admin, to: repository_path(owner.username, repo.slug))
  end

  it "features the repository, then unfeatures it" do
    click_button "Feature"
    expect_flash("Successfully Featured repository")
    expect(page).to have_css(".fa-trophy")
    expect(repo.reload.featured).to be(true)

    click_button "Unfeature"
    expect_flash("Successfully Unfeatured repository")
    expect(page).to have_no_css(".fa-trophy")
    expect(repo.reload.featured).to be(false)
  end

  it "keeps the repository when the delete confirmation is dismissed" do
    dismiss_confirm { click_button "Delete" }
    expect(page).to have_css("h1", text: "Laser Lamp")
    expect(Repository.unscoped.find(repo.id).deleted).to be(false)
  end

  it "hides the repository when the delete is confirmed, and it can be restored" do
    accept_confirm_click "Delete"
    expect(page).to have_current_path(root_path)
    expect_flash("Repository Deleted!")
    hidden = Repository.unscoped.find(repo.id)
    expect(hidden.deleted).to be(true)
    expect(hidden.hidden_reason).to eq("admin_deleted")

    visit admin_deleted_repositories_path
    expect(page).to have_content("Laser Lamp")
    accept_confirm { click_button "Restore" }
    expect_flash("Repository restored.")
    expect(Repository.unscoped.find(repo.id).deleted).to be(false)
    visit repository_path(owner.username, repo.slug)
    expect(page).to have_css("h1", text: "Laser Lamp")
  end
end
