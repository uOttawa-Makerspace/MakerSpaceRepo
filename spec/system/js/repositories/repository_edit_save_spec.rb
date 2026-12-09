# frozen_string_literal: true

require "rails_helper"

# Making a private repository public from its edit page, as an admin and as the owner.
RSpec.describe "Repository edit save", type: :system, skip_bullet: true do
  let(:owner) { create(:user, :regular_user) }
  let!(:repo) do
    create(:repository, :private, owner: owner, description: "Short text",
                                  users: [owner, *create_list(:user, 3, :regular_user)])
  end

  shared_examples "saves public" do
    it "switches a private repository to public and saves" do
      log_in_as(editor, to: edit_repository_path(owner.username, repo.id))
      expect(page).to have_css("form input[type=submit]")
      wait_for_app_js
      handles_before = page.driver.browser.window_handles.size
      choose "repository_share_type_public"
      find("form input[type=submit]").click
      expect(page).to have_text("Project updated successfully!")
      expect(page.driver.browser.window_handles.size).to eq(handles_before)
      expect(repo.reload.share_type).to eq("public")
    end
  end

  context "as an admin" do
    let(:editor) { create(:user, :admin) }

    it_behaves_like "saves public"
  end

  context "as the owner" do
    let(:editor) { owner }

    it_behaves_like "saves public"
  end
end
