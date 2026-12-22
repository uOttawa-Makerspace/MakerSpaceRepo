# frozen_string_literal: true

require "rails_helper"

# The proficient project forms on a 390px phone, with a training whose name is wider than the screen:
# neither the form nor a training requirement row may cross the screen edge.
RSpec.describe "Proficient project forms on a phone", type: :system, skip_bullet: true do
  let(:training) { create(:training, name_en: "Introduction to Additive Manufacturing and Multi-Material 3D Printing") }
  let(:admin) { create(:user, :admin) }

  before { training }

  it "keeps a saved requirement row of the edit form inside the screen" do
    project = create(:proficient_project, training: training)
    TrainingRequirement.create!(proficient_project: project, training: training, level: "Beginner")
    log_in_as(admin)

    on_phone do
      visit edit_proficient_project_path(project)

      expect(page).to have_css("#link-container .upload-file-input")
      wait_for_built_page
      expect(crossing_elements).to eq([])
    end
  end

  it "keeps a requirement row added on the new form inside the screen" do
    log_in_as(admin)

    on_phone do
      visit new_proficient_project_path
      wait_for_app_js
      click_button "New Requirement"

      expect(page).to have_css("#link-container .upload-file-input")
      wait_for_built_page
      expect(crossing_elements).to eq([])
    end
  end
end
