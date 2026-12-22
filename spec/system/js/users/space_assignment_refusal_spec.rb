# frozen_string_literal: true

require "rails_helper"

# The roles page saves a user's spaces as each box is ticked (saveUserSpaces in
# app/javascript/entrypoints/users.js). Real login, real page JS.
RSpec.describe "Refused space assignment", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }
  let!(:member) { create(:user, :staff) }
  let!(:space) { create(:space, name: "Closing Space") }

  it "shows why the change was refused and unticks the box", js_errors: :allow do
    log_in_as(admin, to: manage_roles_admin_users_path)
    wait_for_app_js
    box = "space-closing_space-#{member.id}"
    expect(page).to have_css("label[for='#{box}']")
    space.destroy!

    find("label[for='#{box}']").click

    expect(page).to have_css(".toast.text-bg-danger",
      text: I18n.t("admin_area.users.flash.spaces_not_changed", name: member.name))
    expect(page).to have_field(box, checked: false, visible: :all)
    expect(StaffSpace.where(user: member)).to be_empty
  end
end
