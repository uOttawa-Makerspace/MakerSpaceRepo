# frozen_string_literal: true

require "rails_helper"

# A file that is refused or fails to upload, on the submit form of a proficient project
# (app/javascript/src/direct_uploads.js).
RSpec.describe "Failed direct upload", type: :system, skip_bullet: true do
  let(:project) { create(:proficient_project, title: "Bird house") }
  let(:member) { create(:user, :regular_user, locale: locale) }
  let(:locale) { "en" }
  let!(:item) do
    order = create(:order, :completed, user: member)
    create(:order_item, status: "In progress", proficient_project: project, order: order)
  end
  let(:pdf) { Rails.root.join("spec/support/assets/RepoFile1.pdf").to_s }
  let(:png) { Rails.root.join("spec/support/assets/test.png").to_s }

  before do
    log_in_as(member, to: proficient_project_path(project, locale: locale))
    wait_for_app_js
  end

  def choose_files(*paths)
    find("#submit-project-form input[type=file]").attach_file(paths)
  end

  # The server refuses to start the upload of this file, until uploads_work_again.
  def refuse_upload_of(name)
    page.execute_script(<<~JS, name)
      const name = arguments[0];
      const send = window.realSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.send = function (body) {
        send.call(this, typeof body === "string" && body.includes(name) ? "{}" : body);
      };
    JS
  end

  def uploads_work_again
    page.execute_script("XMLHttpRequest.prototype.send = window.realSend")
  end

  def submit_project
    button = find("#submit-project-form input[type=submit]")
    accept_confirm_click(button.value, I18n.t("confirmations.proficient_projects.submit", locale: locale))
  end

  it "attaches each file once when the form is sent again after one of several failed", js_errors: :allow do
    choose_files(pdf, png)
    refuse_upload_of("test.png")
    submit_project
    expect(page).to have_css(".direct-upload", count: 1, exact_text: I18n.t("uploads.failed", file: "test.png"))
    uploads_work_again

    submit_project

    expect(page).to have_text("Congratulations on submitting this proficient project!")
    expect(item.reload.files.map { |file| file.filename.to_s }).to contain_exactly("RepoFile1.pdf", "test.png")
  end

  describe "on the French page", js_errors: :allow do
    let(:locale) { "fr" }

    it "says in French which file failed" do
      choose_files(png)
      refuse_upload_of("test.png")

      submit_project

      expect(page).to have_css(".direct-upload.border-danger",
                               exact_text: I18n.t("uploads.failed", file: "test.png", locale: :fr))
      expect(page).to have_no_text("Error creating Blob")
    end

    it "says so, and does not ask to try again, when the file is over the limit" do
      choose_files(png)
      # the browser announces a size over the limit, and the server answers as it would for such a file
      page.execute_script(<<~JS)
        const send = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.send = function (body) {
          send.call(this, typeof body === "string" ? body.replace(/"byte_size":[0-9]+/, '"byte_size":2000000000') : body);
        };
      JS

      submit_project

      expect(page).to have_css(".direct-upload.border-danger",
                               exact_text: "test.png est trop volumineux.")
    end

    it "says in French why a pasted file is refused" do
      message = accept_alert do
        page.execute_script(<<~JS)
          document.querySelector("trix-editor").editor.insertFile(new File(["x"], "notes.txt", { type: "text/plain" }));
        JS
      end

      expect(message).to eq(I18n.t("uploads.images_only", locale: :fr))
    end
  end
end
