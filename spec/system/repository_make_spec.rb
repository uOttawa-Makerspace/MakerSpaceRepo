# frozen_string_literal: true

require "rails_helper"

# An admin deleting a make (a copy of a repository) in a browser.
RSpec.describe "Deleting a make in the browser", type: :system, skip_bullet: true do
  let(:original_owner) { create(:user, :regular_user) }
  let(:maker) { create(:user, :regular_user) }
  let(:admin) { create(:user, :admin) }
  let!(:original) { create(:repository, owner: original_owner, users: [original_owner], title: "Original Lamp") }
  let!(:make) do
    create(:repository, owner: maker, users: [maker], title: "My Lamp Copy", make_id: original.id).tap(&:store_id_slug!)
  end

  it "hides the make when an admin confirms, leaving the original in place" do
    log_in_as(admin, to: repository_path(maker.username, make.slug))
    expect(page).to have_css("h1", text: "My Lamp Copy")
    accept_confirm_click "Delete"
    expect(page).to have_current_path(root_path)
    expect_flash("Repository Deleted!")

    expect(Repository.unscoped.find(make.id).deleted).to be(true)
    expect(Repository.exists?(make.id)).to be(false)
    expect(Repository.exists?(original.id)).to be(true)

    visit repository_path(original_owner.username, original.id)
    expect(page).to have_css("h1", text: "Original Lamp")
  end

  it "keeps the make when the confirmation is dismissed" do
    log_in_as(admin, to: repository_path(maker.username, make.slug))
    dismiss_confirm { click_button "Delete" }
    expect(page).to have_css("h1", text: "My Lamp Copy")
    expect(Repository.exists?(make.id)).to be(true)
  end
end
