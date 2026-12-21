# frozen_string_literal: true

require "rails_helper"

# The saved photos, files and videos on a proficient project's edit form: a remove link takes the
# item off the form, and saving the form removes only the items taken off.
RSpec.describe "Removing saved photos, files and videos on the proficient project edit form", type: :system,
                                                                                         skip_bullet: true do
  let(:project) { create(:proficient_project) }
  let!(:kept_photo) { create(:photo, proficient_project: project) }
  let!(:removed_photo) { create(:photo, proficient_project: project) }
  let!(:kept_file) { create(:repo_file, proficient_project: project) }
  let!(:removed_file) { create(:repo_file, proficient_project: project) }

  def open_edit_form
    log_in_as(create(:user, :admin), to: edit_proficient_project_path(project))
    expect(page).to have_css("#image-container .image-item", count: 2)
    wait_for_app_js
  end

  def save_form
    click_button "Update Proficient Project"
    expect(page).to have_current_path(proficient_project_path(project.id))
  end

  it "removes the photo and the file taken off the form and keeps the others" do
    open_edit_form
    find("#image-container .image-remove[data-removal-list-id-param='#{removed_photo.id}']").click
    expect(page).to have_css("#image-container .image-item", count: 1)
    find("#file-container .file-remove[data-removal-list-id-param='#{removed_file.id}']").click
    expect(page).to have_css("#file-container .file-item", count: 1)
    save_form
    expect(project.reload.photos).to contain_exactly(kept_photo)
    expect(project.repo_files).to contain_exactly(kept_file)
  end

  it "keeps every photo and file when nothing is taken off" do
    open_edit_form
    save_form
    expect(project.reload.photos).to contain_exactly(kept_photo, removed_photo)
    expect(project.repo_files).to contain_exactly(kept_file, removed_file)
  end

  it "removes the video taken off the form and keeps the other" do
    kept = create(:video, :with_video, proficient_project: project, processed: true)
    removed = create(:video, :with_video, proficient_project: project, processed: true)
    open_edit_form
    expect(page).to have_css("#video-container .file-item", count: 2)
    find("#video-container .video-remove[data-removal-list-id-param='#{removed.video.first.id}']").click
    expect(page).to have_css("#video-container .file-item", count: 1)
    save_form
    expect(project.videos.reload).to contain_exactly(kept)
  end
end
