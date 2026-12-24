# frozen_string_literal: true

require "rails_helper"

# Images pasted or dropped into an editor (app/javascript/src/direct_uploads.js). The help form has an editor that
# uploads them (rich_text_area); the comments box of a proficient project has one with nowhere to store them
# (trix_editor).
RSpec.describe "Images in an editor", type: :system, skip_bullet: true do
  let(:member) { create(:user, :regular_user, locale: "fr") }

  # Pastes or drops a file, or pastes HTML, the way the browser hands it to the editor
  def give_editor(how, name: nil, type: "image/png", html: nil, to: 0)
    page.execute_script(<<~JS, how, Array(name), type, html, to)
      const [how, names, type, html, to] = arguments;
      const png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
      const data = new DataTransfer();
      for (const name of names) {
        data.items.add(new File([Uint8Array.from(atob(png), (c) => c.charCodeAt(0))], name, { type }));
      }
      if (html) data.setData("text/html", html);
      const editor = document.querySelectorAll("trix-editor")[to];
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

  # The bytes of an upload stay in the browser until release_upload lets them go
  def hold_uploads
    page.execute_script(<<~JS)
      const send = XMLHttpRequest.prototype.send;
      window.heldUploads = [];
      XMLHttpRequest.prototype.send = function (body) {
        if (!(body instanceof Blob)) return send.call(this, body);
        window.heldUploads.push((other) => send.call(this, other ?? body));
      };
    JS
  end

  def wait_for_held_uploads(count)
    wait_until("#{count} uploads not held") { page.evaluate_script("window.heldUploads.length") == count }
  end

  # Sends the oldest held upload: its own bytes, or others that the server refuses
  def release_upload(bytes = nil)
    page.execute_script("window.heldUploads.shift()(arguments[0])", bytes)
  end

  def count_form_sends
    page.execute_script("window.formSends = 0; document.addEventListener('submit', () => window.formSends++, true);")
  end

  def form_sends = page.evaluate_script("window.formSends")

  def image_names(rich_text) = rich_text.body.attachments.map { |attachment| attachment.attachable.filename.to_s }

  describe "while one is going up on the help form" do
    let(:send_label) { I18n.t("help.show.submit", locale: :fr) }
    let(:busy_label) { I18n.t("uploads.uploading", locale: :fr) }

    before do
      log_in_as(member, to: help_path(locale: "fr"))
      wait_for_app_js
      hold_uploads
      fill_in "help_name", with: "Sam Member"
      fill_in "help_email", with: "sam@example.com"
      fill_in "help_subject", with: "The laser cutter is stuck"
      find("trix-editor").set("It looks like this. ")
      give_editor("paste", name: "photo.png")
      wait_for_held_uploads(1)
    end

    it "does not send the form before the image is in, and then sends it with the image" do
      count_form_sends
      expect(page).to have_button(busy_label, disabled: true)
      find_field("help_subject").send_keys(:enter)
      expect(form_sends).to eq(0)

      release_upload
      click_button send_label

      expect(page).to have_text("Your issue has been submitted.")
      expect(image_names(Help.sole.comments)).to eq(["photo.png"])
      perform_enqueued_jobs # the filing job, which queues the mails
      mails = deliver_mail.map { |mail| (mail.text_part || mail).body.decoded }
      expect(mails).to contain_exactly(include("[photo.png]"), include("[photo.png]"))
    end

    # Trix gives an image pasted in linked text the link's address, before its upload has answered
    it "waits for an image pasted inside a link too" do
      release_upload # the one outside the link
      expect(page).to have_button(send_label, disabled: false)
      find("trix-editor").execute_script(<<~JS)
        this.editor.loadHTML('<div><a href="https://example.com/guide">our guide page</a></div>');
        this.editor.setSelectedRange(4);
      JS
      give_editor("paste", name: "linked.png")
      wait_for_held_uploads(1)

      expect(find("trix-editor").evaluate_script("this.editor.getDocument().getAttachments()[0].getHref()"))
        .to eq("https://example.com/guide")
      expect(page).to have_button(busy_label, disabled: true)

      release_upload
      click_button send_label

      expect(page).to have_text("Your issue has been submitted.")
      expect(image_names(Help.sole.comments)).to eq(["linked.png"])
    end

    it "gives the button back when the image is taken out" do
      expect(page).to have_button(busy_label, disabled: true)

      find("trix-editor figure").click
      find("trix-editor [data-trix-action='remove']").click

      expect(page).to have_button(send_label, disabled: false)
    end

    it "gives the button back when the image does not go up", js_errors: :allow do
      expect(page).to have_button(busy_label, disabled: true)

      accept_alert { release_upload("not the image") }

      expect(page).to have_button(send_label, disabled: false)
      expect(page).to have_no_css("trix-editor figure")
    end
  end

  describe "while some are going up on the exam question form" do
    let(:admin) { create(:user, :admin, space: create(:space)) }
    let(:send_label) { I18n.t("questions.new.create") }
    let(:busy_label) { I18n.t("uploads.uploading") }

    before do
      log_in_as(admin, to: new_question_path(n_answers: 2))
      wait_for_app_js
      hold_uploads
    end

    # The editors come in pairs, an answer and its French: 0 and 2 are the two answers
    it "keeps the form from being sent until the images of both editors are in" do
      fill_in "question_description", with: "Which one is a kerf?"
      select "Beginner", from: "question_level"
      editors = all("trix-editor", count: 4)
      editors[0].set("The cut width ")
      editors[2].set("A tool ")
      give_editor("paste", name: "first.png", to: 0)
      give_editor("paste", name: "second.png", to: 2)
      wait_for_held_uploads(2)

      release_upload
      expect(editors[0]).to have_css("figure img[src*='/rails/active_storage/']")
      expect(page).to have_button(busy_label, disabled: true)

      release_upload
      click_button send_label

      expect(page).to have_current_path(questions_path, ignore_query: true)
      answers = Question.order(:id).last.answers.order(:id)
      expect(answers.map { |answer| image_names(answer.description) }).to eq([["first.png"], ["second.png"]])
    end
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
