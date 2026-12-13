# frozen_string_literal: true

require "rails_helper"

# The new repository form after the server refuses the create: the reason is shown and what the user typed stays.
RSpec.describe "Refused repository create", type: :system, skip_bullet: true do
  let(:author) { create(:user, :regular_user) }
  let(:image) { Rails.root.join("spec/support/assets/test.png") }

  before do
    create(:repository, owner: author, title: "Dup", users: [author])
    log_in_as(author, to: new_repository_path(user_username: author.username))
    expect(page).to have_css("#owner_select.tomselected", visible: :all)
    wait_for_app_js
  end

  # The browser logs the 422 response of the refused create.
  it "shows why the create was refused and keeps the title and description", js_errors: :allow do
    fill_in "repository_title", with: "Dup"
    find("trix-editor").click.send_keys("My build notes")
    attach_file "repository_photos", image
    expect(page).to have_css("[data-file-upload-repo-preview] .file-upload-item-preview", text: "test.png")
    choose "repository_share_type_public"
    click_on "Create Repository"

    expect(page).to have_css("#flash .alert-danger",
                             text: "The project was not created. Title Project title is already in use.")
    expect(page).to have_field("repository_title", with: "Dup")
    expect(page).to have_css("trix-editor", text: "My build notes")
    expect(Repository.where(title: "Dup").count).to eq(1)
  end
end
