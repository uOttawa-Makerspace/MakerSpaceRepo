# frozen_string_literal: true

require "rails_helper"

# The page an admin edits a drop-off location on, used in a browser: what each of its buttons sends.
RSpec.describe "Editing a drop-off location in the browser", type: :system do
  let(:admin) { create(:user, :admin) }
  let!(:location) { create(:drop_off_location, name: "Dock") }

  before do
    log_in_as(admin, to: edit_admin_drop_off_location_path(location))
    wait_for_app_js
  end

  it "renames the location with Update" do
    fill_in "drop_off_location[name]", with: "Loading dock"
    click_button "Update Location"

    expect_flash("Drop-off Location renamed successfully")
    expect(DropOffLocation.sole).to have_attributes(id: location.id, name: "Loading dock")
  end

  it "deletes the location with Delete, once confirmed" do
    dismiss_confirm('Delete the drop-off location "Dock"?') { click_button "Delete" }
    expect(page).to have_field("drop_off_location[name]", with: "Dock")
    expect(DropOffLocation.sole).to eq(location)

    accept_confirm('Delete the drop-off location "Dock"?') { click_button "Delete" }

    expect_flash("Drop-off Location Deleted successfully")
    expect(DropOffLocation.count).to eq(0)
  end
end
