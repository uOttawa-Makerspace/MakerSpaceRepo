# frozen_string_literal: true

require "rails_helper"

# The required description on the repository edit form
# (app/javascript/controllers/required_field_controller.js).
RSpec.describe "Repository edit form description", type: :system, skip_bullet: true do
  let(:owner) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, :private, owner: owner, users: [owner]) }
  let(:message) { "Add a description of your project." }

  before do
    repo.update_column(:description, "")
    log_in_as(create(:user, :admin), to: edit_repository_path(owner.username, repo.id))
    expect(page).to have_css("trix-editor")
    wait_for_app_js
    choose "repository_share_type_public"
  end

  it "shows a message beside the empty editor and sends nothing" do
    expect(page).to have_no_text(message)
    click_button "Update Repository"
    expect(page).to have_css("#repository_description_error", text: message)
    expect(page).to have_current_path(edit_repository_path(owner.username, repo.id))
    expect(repo.reload.share_type).to eq("private")
  end

  it "hides the message once a description is typed, and saves" do
    click_button "Update Repository"
    expect(page).to have_text(message)
    find("trix-editor").send_keys("A lamp")
    expect(page).to have_no_text(message)
    click_in_view(find_button("Update Repository"))
    expect(page).to have_text("Project updated successfully!")
    expect(repo.reload.share_type).to eq("public")
  end
end
