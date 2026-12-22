# frozen_string_literal: true

require "rails_helper"

# A direct upload that fails on the new video page (app/javascript/src/direct_uploads.js), which hides its file
# fields while a video goes up. The file input itself is never shown: its label is the control.
RSpec.describe "Failed video upload", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }
  let(:video) { Rails.root.join("spec/support/assets/1sec.mp4") }

  def upload_to(address)
    page.execute_script("document.getElementById('video').dataset.directUploadUrl = arguments[0]", address)
  end

  it "lets another video be chosen and sent, and stores that one only", js_errors: :allow do
    create(:proficient_project, title: "Bird house")
    log_in_as(admin, to: new_video_path)
    wait_for_app_js
    find("#select_proficient_id").select("Bird house")
    find("#video", visible: :all).attach_file(video.to_s)
    address = find("#video", visible: :all)["data-direct-upload-url"]
    upload_to("/no-such-upload")
    within("#choose_video") { click_button "Upload Video" }
    expect(page).to have_css(".direct-upload", text: I18n.t("uploads.failed", file: "1sec.mp4"))

    expect(page).to have_css("label[for=video]", text: "Choose Video...")
    expect(page).to have_css("#video:enabled", visible: :hidden)
    upload_to(address)
    Dir.mktmpdir do |folder|
      other = File.join(folder, "other.mp4")
      FileUtils.cp(video, other)
      find("#video", visible: :all).attach_file(other)
      within("#choose_video") { click_button "Upload Video" }
      expect(page).to have_text("Video Uploaded")
    end

    expect(Video.order(:id).map { |stored| stored.video.map { |file| file.filename.to_s } }).to eq([["other.mp4"]])
  end
end
