# frozen_string_literal: true

require "rails_helper"

# A form that uploads its files, shown again by Back (app/javascript/src/direct_uploads.js).
RSpec.describe "Back to a form that uploaded", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }

  it "is ready to use again after the browser brings it back from its memory" do
    create(:proficient_project, title: "Bird house")
    log_in_as(admin, to: new_video_path)
    wait_for_app_js
    page.execute_script('addEventListener("pageshow", (e) => { window.fromMemory = e.persisted })')
    find("#select_proficient_id").select("Bird house")
    find("#video", visible: :all).attach_file(Rails.root.join("spec/support/assets/1sec.mp4").to_s)
    within("#choose_video") { click_button "Upload Video" }
    expect(page).to have_text("Video Uploaded")

    page.go_back

    within("#choose_video") do
      expect(page).to have_button("Upload Video", disabled: false)
      expect(page).to have_no_css(".direct-upload")
      expect(page).to have_css("label[for=video]", text: "Choose Video...")
      expect(page).to have_css("#video:enabled", visible: :hidden)
      # the one hidden field left is the empty one Rails writes for a multiple file field
      expect(page).to have_css("input[type=hidden][name='video[video][]']", count: 1, visible: :all)
    end
    expect(page.evaluate_script("window.fromMemory")).to be(true)
  end

  it "is ready to use again when Turbo's copy shows a form whose upload had finished", js_errors: :allow do
    create(:training) unless Training.any?
    log_in_as(admin, to: learning_area_index_path)
    turbo_visit_and_wait(new_learning_area_path)
    find("#learning_module_scorm_enabled").check
    package = Rails.root.join("spec/support/assets/RepoFile1.pdf").to_s
    find("input[type=file][data-direct-upload-url]").attach_file(package)
    # the file goes up, then the connection drops as the form is sent
    page.execute_script(<<~JS)
      const send = window.fetch;
      window.fetch = (url, options) =>
        options?.method?.toUpperCase() === "POST" ? Promise.reject(new TypeError("offline")) : send(url, options);
    JS
    find("#waiting-save-button").click
    expect(page).to have_css(".direct-upload", text: "RepoFile1.pdf")
    expect(page).to have_button(I18n.t("learning_area.form.create"), disabled: false)
    turbo_visit_and_wait(learning_area_index_path)

    go_back_and_wait

    expect(page).to have_css("input[type=file][data-direct-upload-url]:enabled")
    expect(find("input[type=file][data-direct-upload-url]").value).to end_with("RepoFile1.pdf")
    expect(page).to have_no_css(".direct-upload")
    expect(page).to have_css("input[type=hidden][name='learning_module[scorm_package]']", count: 1, visible: :all)
  end

  it "is ready to use again when Turbo's copy shows it as it was mid-upload" do
    create(:training) unless Training.any?
    log_in_as(admin, to: learning_area_index_path)
    turbo_visit_and_wait(new_learning_area_path)
    find("#learning_module_scorm_enabled").check
    package = Rails.root.join("spec/support/assets/RepoFile1.pdf").to_s
    find("input[type=file][data-direct-upload-url]").attach_file(package)
    # the upload never gets an answer, so the page is left while it is under way
    page.execute_script("XMLHttpRequest.prototype.send = function () {}")
    find("#waiting-save-button").click
    expect(page).to have_button(I18n.t("uploads.uploading"), disabled: true)
    turbo_visit_and_wait(learning_area_index_path)

    go_back_and_wait

    expect(page).to have_button(I18n.t("learning_area.form.create"), disabled: false)
    expect(page).to have_no_css(".direct-upload")
    expect(page).to have_css("input[type=file][data-direct-upload-url]:enabled")
  end
end
