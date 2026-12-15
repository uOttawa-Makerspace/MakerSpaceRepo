# frozen_string_literal: true

require "rails_helper"

# The proficient project list and requests pages open their dialogs through the page's
# launch-modal controller, which fills in the title or item number, loads the dialog body
# and closes the dialog again.
RSpec.describe "Proficient project dialogs", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }
  let!(:order_item) do
    create(:order_item, status: "Waiting for approval", order: create(:order, :completed, user: create(:user)))
  end

  {
    "Show" => ["#order-item-modal", "Order Item #", "#order-item-modal-rendered"],
    "Approve" => ["#approve-order-item-modal", "Approve Order Item #", "#approve-order-item-modal-rendered form"],
    "Revoke" => ["#revoke-order-item-modal", "Revoke Order Item #", "#revoke-order-item-modal-rendered form"]
  }.each do |button, (dialog, title, body)|
    it "opens the #{button} dialog with the item's number and body, and closes it" do
      log_in_as(admin, to: requests_proficient_projects_path)
      wait_for_app_js
      within("tr", text: order_item.proficient_project.title) { click_button button }

      expect(page).to have_css(dialog, visible: :visible)
      within(dialog) do
        expect(page).to have_css(".modal-title", text: "#{title}#{order_item.id}")
        expect(page).to have_css(body)
        within(".modal-footer") { click_button "Close" }
      end
      expect(page).to have_no_css(dialog, visible: :visible)
    end
  end

  it "opens a project's preview from its photo on the list page, and closes it" do
    project = create(:photo, :in_proficient_project).proficient_project
    log_in_as(admin, to: proficient_projects_path)
    wait_for_app_js
    click_button project.training.localized_name
    find(".projects-image[data-id='#{project.id}']").click

    within("#proficient-project-modal") do
      expect(page).to have_css(".modal-title", text: "Preview: #{project.title}")
      expect(page).to have_css("#proficient-project-modal-rendered", text: project.title)
      find(".btn-close").click
    end
    expect(page).to have_no_css("#proficient-project-modal", visible: :visible)
  end
end
