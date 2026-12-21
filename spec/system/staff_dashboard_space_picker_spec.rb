# frozen_string_literal: true

require "rails_helper"

# The "current space" select of the staff dashboard heading: choosing another space saves it as the staff
# member's space and reloads the page showing that space.
RSpec.describe "Staff dashboard space picker", type: :system do
  let!(:space) { create(:space, name: "Alpha Lab") }
  let!(:other) { create(:space, name: "Beta Lab") }
  let!(:staff) { create(:user, :staff, space: space) }

  before do
    create(:staff_space, user: staff, space: space)
    create(:staff_space, user: staff, space: other)
    log_in_as(staff, to: staff_dashboard_index_path)
  end

  it "switches the staff member to the chosen space and reloads the page" do
    expect(page).to have_select("space_id", selected: "Alpha Lab")

    select "Beta Lab", from: "space_id"

    expect(page).to have_select("space_id", selected: "Beta Lab")
    expect(page).to have_text(I18n.t("staff_dashboard.flash.space_changed"))
    expect(staff.reload.space_id).to eq(other.id)
  end
end
