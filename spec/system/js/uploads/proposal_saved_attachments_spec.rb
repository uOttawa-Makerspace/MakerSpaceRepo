# frozen_string_literal: true

require "rails_helper"

# The stored photos and files on a project proposal's edit form: each has its own remove button,
# and saving the form removes only the items taken off.
RSpec.describe "Removing stored photos and files on the project proposal edit form", type: :system, skip_bullet: true do
  let(:owner) { create(:user, :regular_user) }
  let(:proposal) { create(:project_proposal, user: owner) }
  let(:png) { Rails.root.join("spec/support/assets/avatar.png") }

  def attach_photo(name)
    proposal.photos.attach(io: File.open(png), filename: name, content_type: "image/png")
    proposal.photos.attachments.max_by(&:id)
  end

  def attach_file(name)
    proposal.project_files.attach(io: StringIO.new(name), filename: name, content_type: "text/plain")
    proposal.project_files.attachments.max_by(&:id)
  end

  def file_rows = "li[data-removal-list-target='item']"

  def open_edit_form
    log_in_as(owner, to: edit_project_proposal_path(proposal))
    wait_for_app_js
  end

  def save_form
    click_button "Update Project Proposal"
    expect(page).to have_current_path(project_proposal_path(proposal.reload))
  end

  it "removes exactly the one of two same-named photos taken off the form" do
    kept = attach_photo("lamp.png")
    removed = attach_photo("lamp.png")
    open_edit_form
    expect(page).to have_css(".file-upload-item-preview", count: 2)
    within(all(".file-upload-item-preview")[1]) { click_button "Delete" }
    expect(page).to have_css(".file-upload-item-preview", count: 1)
    save_form
    expect(proposal.photos.attachments.map(&:id)).to eq([kept.id])
    expect(ActiveStorage::Attachment.exists?(removed.id)).to be(false)
  end

  it "removes exactly the one of two same-named files taken off the form, from the keyboard" do
    kept = attach_file("plan.txt")
    removed = attach_file("plan.txt")
    open_edit_form
    expect(page).to have_css(file_rows, count: 2)
    within(all(file_rows)[1]) { find_button("Delete plan.txt", enable_aria_label: true).send_keys(:enter) }
    expect(page).to have_css(file_rows, count: 1)
    save_form
    expect(proposal.project_files.attachments.map(&:id)).to eq([kept.id])
    expect(ActiveStorage::Attachment.exists?(removed.id)).to be(false)
  end

  it "keeps every stored file when none is taken off" do
    files = [attach_file("plan.txt"), attach_file("parts.txt")]
    open_edit_form
    expect(page).to have_css(file_rows, count: 2)
    save_form
    expect(proposal.project_files.attachments).to match_array(files)
  end
end
