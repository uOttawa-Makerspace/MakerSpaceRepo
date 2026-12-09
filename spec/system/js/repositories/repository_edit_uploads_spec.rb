# frozen_string_literal: true

require "rails_helper"

# Photos and files added through the edit form uploaders are saved with the rest of the edit.
RSpec.describe "Repository edit uploads", type: :system, skip_bullet: true do
  let(:owner) { create(:user, :regular_user) }

  it "saves added photos and files with the switch to public" do
    repo = create(:repository, :private, owner: owner, users: [owner])
    log_in_as(owner, to: edit_repository_path(owner.username, repo.id))
    expect(page).to have_css("form input[type=submit]")
    wait_for_app_js
    png = Rails.root.join("spec/support/assets/avatar.png").to_s
    pdf = Rails.root.join("spec/support/assets/RepoFile1.pdf").to_s
    find("#repository_photos", visible: :all).attach_file([png, png])
    find("#repository_repo_files_attributes", visible: :all).attach_file([pdf, pdf])
    expect(page).to have_css("[data-file-upload-repo-preview] .file-upload-item-preview", count: 3)
    choose "repository_share_type_public"
    find("form input[type=submit]").click
    expect(page).to have_text("Project updated successfully!")
    expect(repo.reload.share_type).to eq("public")
    expect(repo.photos.count).to eq(3)
    expect(repo.repo_files.count).to eq(2)
  end
end
