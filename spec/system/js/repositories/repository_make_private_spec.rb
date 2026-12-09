# frozen_string_literal: true

require "rails_helper"

# Switching a public repository to private on the edit form: the password
# field appears with the Private choice, and the password saved with it is the
# one the password page accepts.
RSpec.describe "Making a repository private in the browser", type: :system, skip_bullet: true do
  let(:owner) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, users: [owner], title: "Open Lamp") }

  before do
    repo.store_id_slug!
    log_in_as(owner, to: edit_repository_path(owner.username, repo.id))
    expect(page).to have_css("#repository_share_type_public:checked")
    wait_for_app_js
  end

  it "reveals the password field on Private, hides it again on Public" do
    expect(page).to have_no_field("password_repo_field")
    find("#repository_share_type_private").click
    expect(page).to have_field("password_repo_field")
    find("#repository_share_type_public").click
    expect(page).to have_no_field("password_repo_field")
  end

  it "saves the repository as private with a password that unlocks it" do
    find("#repository_share_type_private").click
    fill_in "password_repo_field", with: "lamp-Pass-9"
    click_button "Update Repository"

    expect_flash("Project updated successfully!")
    saved = repo.reload
    expect(saved.share_type).to eq("private")
    expect(saved.pword == "lamp-Pass-9").to be(true)
    expect(saved.pword == "nope").to be(false)

    # the owner is let straight in; a visitor with no session meets the password page
    expect(page).to have_css("h1", text: "Open Lamp")
    using_session("visitor") do
      visit repository_path(owner.username, saved.slug)
      expect(page).to have_current_path(password_entry_repository_path(owner.username, saved.id))
      fill_in "password", with: "nope"
      click_button "View Page/Voir la page"
      expect(page).to have_css("#flash", text: "Incorrect password. Try again!")
      expect(page).to have_no_css("h1", text: "Open Lamp")
      fill_in "password", with: "lamp-Pass-9"
      click_button "View Page/Voir la page"
      expect(page).to have_css("h1", text: "Open Lamp")
    end
  end
end
