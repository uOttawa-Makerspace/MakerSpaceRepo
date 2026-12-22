# frozen_string_literal: true

require "rails_helper"

# The buttons of a proficient project's page: removing a prerequisite.
RSpec.describe "Proficient project page", type: :system, skip_bullet: true do
  let(:project) { create(:proficient_project, title: "Bird house") }

  describe "removing a prerequisite" do
    let(:required) { create(:proficient_project, title: "Simple box") }
    let!(:requirement) { ProjectRequirement.create!(proficient_project: project, required_project: required) }

    before { create(:photo, proficient_project: required) }

    it "asks, removes the requirement and takes the project off the list" do
      log_in_as(create(:user, :admin), to: proficient_project_path(project))
      expect(page).to have_link("Simple box")

      accept_confirm_click("Unfollow", I18n.t("confirmations.proficient_projects.remove_requirement"))

      expect(page).to have_text("Removed Project Requirement")
      expect(page).to have_no_link("Simple box")
      expect(page).to have_no_button("Unfollow")
      expect(page).to have_current_path(proficient_project_path(project))
      expect(ProjectRequirement.exists?(requirement.id)).to be(false)
      expect(ProficientProject.exists?(required.id)).to be(true)
    end
  end
end
