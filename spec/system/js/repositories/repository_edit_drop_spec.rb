# frozen_string_literal: true

require "rails_helper"

# Files dropped on the repository edit form outside its drop zones
# (app/javascript/controllers/repository_drop_controller.js).
RSpec.describe "Repository edit form drops", type: :system, skip_bullet: true do
  let(:owner) { create(:user, :regular_user) }
  let!(:repo) { create(:repository, owner: owner, users: [owner]) }
  let(:photo_previews) { "[data-file-upload-repo-preview] .file-upload-item-preview" }
  let(:file_previews) { "[data-file-upload-file-preview] .file-upload-item-preview" }

  let(:png) { "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==" }

  before do
    log_in_as(owner, to: edit_repository_path(owner.username, repo.id))
    expect(page).to have_css(photo_previews, count: 1)
    wait_for_app_js
  end

  # Drops the files on the element and answers whether the drop was taken, so the browser opens nothing.
  def drop_files(selector, *files)
    page.evaluate_script(<<~JS, selector, files)
      ((selector, files) => {
        const bytes = Uint8Array.from(atob("#{png}"), (c) => c.charCodeAt(0));
        const transfer = new DataTransfer();
        files.forEach(([name, type]) => transfer.items.add(new File([bytes], name, { type })));
        const drop = new DragEvent("drop", { bubbles: true, cancelable: true, dataTransfer: transfer });
        document.querySelector(selector).dispatchEvent(drop);
        return drop.defaultPrevented;
      })(arguments[0], arguments[1])
    JS
  end

  it "keeps the page and adds a gallery image dropped outside the drop zones to the photos" do
    expect(drop_files("label[for=repository_title]", %w[dot.png image/png])).to be(true)
    expect(page).to have_css(photo_previews, count: 2)
    expect(page).to have_current_path(edit_repository_path(owner.username, repo.id))
    click_button "Update Repository"
    expect(page).to have_text("Project updated successfully!")
    expect(repo.reload.photos.count).to eq(2)
  end

  it "adds a file that is not an image to the project files" do
    expect(drop_files("label[for=repository_title]", %w[notes.pdf application/pdf])).to be(true)
    expect(page).to have_css(file_previews, count: 1)
    expect(page).to have_css(photo_previews, count: 1)
  end

  it "keeps out a mixed drop and names the drop areas" do
    expect(drop_files("label[for=repository_title]", %w[dot.png image/png], %w[notes.pdf application/pdf])).to be(true)
    expect(page).to have_text("Drop files on the Gallery or Project files area.")
    expect(page).to have_css(photo_previews, count: 1)
    expect(page).to have_no_css(file_previews)
  end

  it "still takes a drop on the gallery drop zone once" do
    expect(drop_files("[data-file-upload-repo-preview]", %w[dot.png image/png])).to be(true)
    expect(page).to have_css(photo_previews, count: 2)
    expect(page).to have_no_text("Drop files on the Gallery or Project files area.")
  end
end
