# frozen_string_literal: true

require "rails_helper"

# The new repository form, filled in and submitted in a browser: the Trix
# description, the file inputs, the category and equipment pickers, the owner
# picker and the share type radios all end up in the stored repository.
RSpec.describe "Creating a repository in the browser", type: :system, skip_bullet: true do
  let(:author) { create(:user, :regular_user) }
  let!(:co_owner) { create(:user, :regular_user, username: "zeldaqx") }
  let(:photo) { Rails.root.join("spec/support/assets/test.png") }
  let(:document) { Rails.root.join("spec/support/assets/RepoFile1.pdf") }

  before do
    create(:category_option, name: "Robotics")
    create(:equipment_option, name: "Soldering Iron")
    log_in_as(author, to: new_repository_path(user_username: author.username))
    expect(page).to have_css("#owner_select.tomselected", visible: :all)
    wait_for_app_js
  end

  def pick_from_picker(select_id, typed, option_text)
    wrapper = find("##{select_id} + .ts-wrapper")
    wrapper.find(".ts-control input").send_keys(typed)
    wrapper.find(".ts-dropdown .option", text: option_text).click
    expect(wrapper).to have_css(".ts-control .item", text: option_text)
  end

  def fill_in_the_form
    fill_in "repository_title", with: "Pocket Robot"
    find("trix-editor").click.send_keys("A robot that fits in a pocket")
    attach_file "Select pictures", photo
    attach_file "Project files", document
    pick_from_picker("repository_categories", "Rob", "Robotics")
    pick_from_picker("repository_equipments", "Sold", "Soldering Iron")
    pick_from_picker("owner_select", "zeldaq", "zeldaqx")
    find("#repository_share_type_private").click
    fill_in "password_repo_field", with: "s3cret-Pass"
  end

  it "stores the repository as typed and opens its page" do
    fill_in_the_form
    expect(page).to have_css(".file-upload-item-preview span", text: "test.png")
    expect(page).to have_css(".file-upload-item-preview span", text: "RepoFile1.pdf")
    click_button "Create Repository"

    expect(page).to have_css("h1", text: "Pocket Robot")
    expect(page).to have_content("A robot that fits in a pocket")
    expect(page).to have_link("Robotics")
    expect(page).to have_link("Soldering Iron")
    expect(page).to have_link("RepoFile1.pdf")

    repository = Repository.find_by!(title: "Pocket Robot")
    expect(page).to have_current_path(repository_path(author.username, repository.slug))
    expect(repository.user_id).to eq(author.id)
    expect(repository.share_type).to eq("private")
    expect(repository.pword == "s3cret-Pass").to be(true)
    expect(repository.pword == "wrong").to be(false)
    expect(repository.description).to include("A robot that fits in a pocket")
    expect(repository.photos.map { |p| p.image.filename.to_s }).to eq(["test.png"])
    expect(repository.repo_files.map { |f| f.file.filename.to_s }).to eq(["RepoFile1.pdf"])
    expect(repository.categories.pluck(:name)).to eq(["Robotics"])
    expect(repository.equipments.pluck(:name)).to eq(["Soldering Iron"])
    expect(repository.users).to contain_exactly(author, co_owner)
  end
end
