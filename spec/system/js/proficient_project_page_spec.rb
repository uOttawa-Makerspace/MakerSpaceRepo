# frozen_string_literal: true

require "rails_helper"

# The buttons of a proficient project's page: removing a prerequisite, and submitting the project with a file.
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

  # The member's project, bought and not yet submitted.
  def buy_for(member)
    order = create(:order, :completed, user: member)
    create(:order_item, status: "In progress", proficient_project: project, order: order)
  end

  describe "submitting with a file" do
    let(:member) { create(:user, :regular_user) }
    let!(:item) { buy_for(member) }
    let(:question) { I18n.t("confirmations.proficient_projects.submit") }

    before do
      log_in_as(member, to: proficient_project_path(project))
      wait_for_app_js
      find("#submit-project-form input[type=file]")
        .attach_file(Rails.root.join("spec/support/assets/RepoFile1.pdf").to_s)
    end

    # Answers the questions itself and keeps each one asked, across the visit that follows the submit.
    def answer_questions_with_yes
      page.execute_script(<<~JS)
        sessionStorage.setItem("asked", "[]");
        window.confirm = (message) => {
          sessionStorage.setItem("asked", JSON.stringify([...JSON.parse(sessionStorage.getItem("asked")), message]));
          return true;
        };
      JS
    end

    def questions_asked
      JSON.parse(page.evaluate_script("sessionStorage.getItem('asked')"))
    end

    it "asks once and sends the project with the file" do
      answer_questions_with_yes

      click_button "Submit Project"

      expect(page).to have_text("Congratulations on submitting this proficient project!")
      expect(questions_asked).to eq([question])
      expect(item.reload.status).to eq("Waiting for approval")
      expect(item.files.map { |file| file.filename.to_s }).to eq(["RepoFile1.pdf"])
    end

    it "sends and uploads nothing when declined, and asks again on the next click" do
      expect { dismiss_confirm_click("Submit Project", question) }.not_to change(ActiveStorage::Blob, :count)

      expect(page).to have_button("Submit Project", disabled: false)
      expect(page).to have_no_css(".direct-upload")
      expect(item.reload.status).to eq("In progress")

      accept_confirm_click("Submit Project", question)
      expect(page).to have_text("Congratulations on submitting this proficient project!")
      expect(item.reload.status).to eq("Waiting for approval")
    end

    it "gives the button its label back after a failed upload, and asks again", js_errors: :allow do
      page.execute_script("arguments[0].dataset.directUploadUrl = '/no-such-upload'",
                          find("#submit-project-form input[type=file]"))

      accept_confirm_click("Submit Project", question)

      expect(page).to have_css(".direct-upload", text: I18n.t("uploads.failed", file: "RepoFile1.pdf"))
      expect(page).to have_button("Submit Project", disabled: false)
      dismiss_confirm_click("Submit Project", question)
      expect(item.reload.status).to eq("In progress")
    end
  end

  it "words the upload in the page's language on its submit button" do
    member = create(:user, :regular_user, locale: "fr")
    buy_for(member)
    log_in_as(member, to: proficient_project_path(project, locale: "fr"))
    wait_for_app_js

    page.execute_script(<<~JS)
      document.querySelector("#submit-project-form input[type=file]").dispatchEvent(
        new CustomEvent("direct-upload:initialize", { bubbles: true, detail: { id: 1, file: { name: "a.pdf" } } }));
    JS

    expect(page).to have_button(I18n.t("uploads.uploading", locale: :fr), disabled: true)
  end
end
