# frozen_string_literal: true

require "rails_helper"

# The key certifications tab of the profile page uploads a chosen PDF with the page script
# (uploadKeyCert in app/javascript/entrypoints/users.js). Real login, real page JS.
RSpec.describe "Key certification upload", type: :system, skip_bullet: true do
  let(:member) { create(:user, :staff) }
  let!(:certification) { create(:key_certification, user: member) }
  let(:pdf_path) { Rails.root.join("spec/support/assets/RepoFile1.pdf") }

  def store_non_pdf(slot)
    blob = ActiveStorage::Blob.create_and_upload!(io: File.open(Rails.root.join("spec/support/assets/test.png")),
      filename: "old.png", content_type: "image/png", identify: false)
    ActiveStorage::Attachment.create!(record: certification, name: "pdf_file_#{slot}", blob: blob)
  end

  def open_key_certs_tab
    log_in_as(member, to: user_path(member.username))
    wait_for_app_js
    page.execute_script("document.getElementById('key-certs-tab').click()")
  end

  it "shows the member which stored slot must be replaced when it blocks an upload",
    js_errors: :allow do
    store_non_pdf(2)
    open_key_certs_tab
    attach_file "pdf_file_3", pdf_path
    expect(page).to have_css(".toast.text-bg-danger",
      text: "The #{KeyCertification.file_label(2)} file must be a PDF file.")
    expect(certification.reload.pdf_file_3).not_to be_attached
  end

  it "uploads the PDF when no stored slot blocks it" do
    open_key_certs_tab
    attach_file "pdf_file_3", pdf_path
    expect(page).to have_css("#pdf_file_3_hide", visible: :visible)
    expect(certification.reload.pdf_file_3).to be_attached
  end
end
