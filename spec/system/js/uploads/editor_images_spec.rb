# frozen_string_literal: true

require "rails_helper"

# Images pasted or dropped into an editor (app/javascript/src/direct_uploads.js). The help form has an editor that
# uploads them (rich_text_area); the comments box of a proficient project has one with nowhere to store them
# (trix_editor).
RSpec.describe "Images in an editor", type: :system, skip_bullet: true do
  let(:member) { create(:user, :regular_user, locale: "fr") }

  # Pastes or drops a file, or pastes HTML, the way the browser hands it to the editor
  def give_editor(how, name: nil, type: "image/png", html: nil)
    page.execute_script(<<~JS, how, Array(name), type, html)
      const [how, names, type, html] = arguments;
      const png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
      const data = new DataTransfer();
      for (const name of names) {
        data.items.add(new File([Uint8Array.from(atob(png), (c) => c.charCodeAt(0))], name, { type }));
      }
      if (html) data.setData("text/html", html);
      const editor = document.querySelector("trix-editor");
      editor.focus();
      const options = { dataTransfer: data, bubbles: true, cancelable: true };
      editor.dispatchEvent(how === "drop"
        ? new DragEvent("drop", options)
        : new InputEvent("beforeinput", { ...options, inputType: "insertFromPaste" }));
    JS
  end

  def stored_html
    find("trix-editor").evaluate_script("document.getElementById(this.getAttribute('input')).value")
  end

  describe "that uploads them" do
    before do
      log_in_as(member, to: help_path(locale: "fr"))
      wait_for_app_js
    end

    it "keeps an image that went up" do
      give_editor("paste", name: "photo.png")

      expect(page).to have_css("trix-editor figure img[src*='/rails/active_storage/']")
    end

    it "says which image did not go up and takes it out of the editor", js_errors: :allow do
      page.execute_script("document.querySelector('trix-editor').dataset.directUploadUrl = '/no-such-upload'")

      message = accept_alert { give_editor("paste", name: "photo.png") }

      expect(message).to eq(I18n.t("uploads.failed", file: "photo.png", locale: :fr))
      expect(page).to have_no_css("trix-editor figure")
      expect(stored_html).not_to include("photo.png")
    end

    it "says in French that only images can be attached" do
      message = accept_alert { give_editor("paste", name: "notes.txt", type: "text/plain") }

      expect(message).to eq(I18n.t("uploads.images_only", locale: :fr))
    end
  end

  describe "with nowhere to store them" do
    let(:project) { create(:proficient_project, title: "Bird house") }
    let!(:item) do
      order = create(:order, :completed, user: member)
      create(:order_item, status: "In progress", proficient_project: project, order: order)
    end

    before do
      log_in_as(member, to: proficient_project_path(project, locale: "fr"))
      wait_for_app_js
    end

    { "paste" => "pasted", "drop" => "dropped" }.each do |how, done|
      it "refuses a #{done} image and says images cannot be added there" do
        message = accept_alert { give_editor(how, name: "photo.png") }

        expect(message).to eq(I18n.t("uploads.no_images", locale: :fr))
        expect(page).to have_no_css("trix-editor figure")
      end
    end

    it "says so once for two files dropped together" do
      page.execute_script("window.told = []; window.alert = (message) => window.told.push(message);")

      give_editor("drop", name: %w[one.png two.png])

      # the editor reads the dropped files first, then asks about them all at once
      wait_until("no refusal shown") { page.evaluate_script("window.told.length").positive? }
      expect(page.evaluate_script("window.told")).to eq([I18n.t("uploads.no_images", locale: :fr)])
      expect(page).to have_no_css("trix-editor figure")
    end

    it "says the same for any other file" do
      message = accept_alert { give_editor("paste", name: "notes.txt", type: "text/plain") }

      expect(message).to eq(I18n.t("uploads.no_images", locale: :fr))
    end

    # the browser here cannot reach the other site, and logs that
    it "still takes pasted text holding an image of another site, and stores it", js_errors: :allow do
      give_editor("paste", html: 'Voici <img src="https://example.com/photo.png" width="10" height="10">')
      expect(page).to have_css("trix-editor figure img[src='https://example.com/photo.png']", visible: :all)

      button = find("#submit-project-form input[type=submit]")
      accept_confirm_click(button.value, I18n.t("confirmations.proficient_projects.submit", locale: :fr))

      expect(page).to have_current_path(proficient_project_path(project), ignore_query: true)
      expect(page).to have_no_css("#submit-project-form")
      expect(item.reload.user_comments).to include("Voici", "https://example.com/photo.png")
    end
  end
end
