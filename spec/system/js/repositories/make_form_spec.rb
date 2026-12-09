# frozen_string_literal: true

require "rails_helper"

# The make form opened from the Make button on a repository page, submitted in a
# real browser (the request specs cannot see the HTTP method a browser sends).
RSpec.describe "Making a repository from its page", type: :system, skip_bullet: true do
  let(:owner) { create(:user, :regular_user) }
  let(:maker) { create(:user, :regular_user) }
  let!(:original) do
    create(:repository, owner: owner, users: [owner], title: "Original Lamp",
                        license: "Creative Commons - Attribution").tap(&:store_id_slug!)
  end
  let(:image) { Rails.root.join("spec/support/assets/avatar.png").to_s }

  before do
    Category.create!(name: "Laser", repository_id: original.id)
    Equipment.create!(name: "Cutter", repository_id: original.id)
  end

  it "creates the make and lands on it" do
    log_in_as(maker, to: repository_path(owner.username, original.slug))
    click_link "Make"
    expect(page).to have_css("h1", text: "New Make")
    wait_for_app_js

    fill_in "repository_title", with: "My Lamp"
    find("trix-editor").click.send_keys("Built it from the plans")
    attach_file "images[]", image
    click_button "Create Repository"

    expect(page).to have_css("h1", text: "My Lamp")
    made = Repository.find_by!(title: "My Lamp")
    expect(page).to have_current_path(repository_path(maker.username, made.slug))
    expect(made.make_id).to eq(original.id)
    expect(made.owner).to eq(maker)
    expect(made.users).to eq([maker])
    expect(made.photos.count).to eq(1)
    expect(made.categories.pluck(:name)).to eq(["Laser"])
    expect(made.equipments.pluck(:name)).to eq(["Cutter"])
    expect(original.reload.make).to eq(1)
  end

  it "shows the form again with the input and an error when the make is invalid" do
    log_in_as(maker, to: makes_new_path(owner.username, original.id))
    wait_for_app_js

    fill_in "repository_title", with: "No Photo Lamp"
    find("trix-editor").click.send_keys("Forgot the picture")
    click_button "Create Repository"

    expect(page).to have_css("h1", text: "New Make")
    expect(page).to have_field("repository_title", with: "No Photo Lamp")
    expect(page).to have_css(".alert, [role=alert]")
    expect(Repository.where(make_id: original.id)).to be_empty
  end
end
