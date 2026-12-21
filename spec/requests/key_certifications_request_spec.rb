require "rails_helper"

# Chunk 12: KeyCertificationsController (uploaded safety-training PDFs of
# staff / Teams members). Gate: staff, admin or Teams-program member
# (`ensure_can_request_keys`); everyone else goes to root, guests to the sign-in page,
# with "You don't have access to that page.". Writes (update, destroy_pdf) only act
# when the key certification belongs to the current user: for anyone else
# (admins included) update and destroy_pdf refuse with a message.

RSpec.describe "Key certifications", type: :request,
  mutant_expression: ["KeyCertificationsController*", "KeyAreaAccess#ensure_can_request_keys"] do
  let(:owner) { create(:user, :staff) }
  let!(:key_cert) { create(:key_certification, user_id: owner.id) }
  let(:second_pdf) { fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile2.pdf"), "application/pdf") }
  let(:pdf) { fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile1.pdf"), "application/pdf") }

  let(:not_owner_message) { "You can't change this certification. Only its owner can upload or delete its files." }
  let(:stored_slot_message) { "file must be a PDF file." }

  def teams_member
    create(:user, :regular_user).tap { |u| Program.create!(user: u, program_type: Program::TEAMS) }
  end

  %i[regular volunteer].each do |role|
    it "bounces a #{role} from show/update/destroy_pdf" do
      sign_in_as(role)
      get key_certification_path(key_cert)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      patch key_certification_path(key_cert), params: { pdf_file_1: pdf }
      expect(response).to redirect_to(root_path)
      expect(key_cert.reload.pdf_file_1).not_to be_attached
    end
  end

  it "sends a guest to the sign-in page, remembering the page, and changes nothing" do
    get key_certification_path(key_cert)
    expect(response).to redirect_to(login_path(back_to: key_certification_path(key_cert)))
    patch key_certification_path(key_cert), params: { pdf_file_1: pdf }
    expect(response).to redirect_to(login_path)
    expect(key_cert.reload.pdf_file_1).not_to be_attached
  end

  it "lets the owner show the page" do
    log_in!(owner)
    get key_certification_path(key_cert)
    expect(response).to have_http_status(:ok)
  end

  it "redirects staff who are not the owner to their own user page with an alert" do
    other = log_in!(create(:user, :staff))
    get key_certification_path(key_cert)
    expect(response).to redirect_to(user_path(other.username))
    expect(flash[:alert]).to eq("You cannot access this page")
  end

  it "lets an admin view anyone's page" do
    sign_in_as(:admin)
    get key_certification_path(key_cert)
    expect(response).to have_http_status(:ok)
  end

  it "admits a Teams-program member (their own record only)" do
    member = teams_member
    mine = create(:key_certification, user_id: member.id)
    log_in!(member)
    get key_certification_path(mine)
    expect(response).to have_http_status(:ok)
    get key_certification_path(key_cert)
    expect(response).to redirect_to(user_path(member.username))
  end

  describe "PATCH update", mutant_expression: "KeyCertificationsController#update" do
    it "attaches the PDF for the owner (html redirects back, json answers a message)" do
      log_in!(owner)
      patch key_certification_path(key_cert), params: { pdf_file_1: pdf }, headers: { "HTTP_REFERER" => "http://www.example.com/x" }
      expect(response).to redirect_to("/x")
      expect(key_cert.reload.pdf_file_1).to be_attached
      patch key_certification_path(key_cert, format: :json), params: { pdf_file_2: pdf }
      expect(JSON.parse(response.body)).to eq("message" => "Successfully updated key certifications")
      expect(key_cert.reload.pdf_file_2).to be_attached
    end

    it "replaces an existing file in the same slot" do
      log_in!(owner)
      patch key_certification_path(key_cert), params: { pdf_file_1: pdf }
      first = key_cert.reload.pdf_file_1.blob.id
      patch key_certification_path(key_cert), params: { pdf_file_1: fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile2.pdf"), "application/pdf") }
      expect(key_cert.reload.pdf_file_1.blob.id).not_to eq(first)
    end

    it "purges the replaced blob once the new file is saved" do
      log_in!(owner)
      patch key_certification_path(key_cert), params: { "pdf_file_1" => pdf }
      first = key_cert.reload.pdf_file_1.blob
      patch key_certification_path(key_cert), params: { "pdf_file_1" => second_pdf }
      perform_enqueued_jobs
      expect(ActiveStorage::Blob.exists?(first.id)).to be(false)
      expect(key_cert.reload.pdf_file_1.blob.filename.to_s).to eq("#{owner.name.parameterize}-WHMIS.pdf")
    end

    context "when several slots are submitted" do
      let(:not_a_pdf) { fixture_file_upload(Rails.root.join("spec/support/assets/test.png"), "image/png") }
      let(:third_pdf) { fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile1.pdf"), "application/pdf") }

      before do
        log_in!(owner)
        patch key_certification_path(key_cert), params: { "pdf_file_1" => pdf, "pdf_file_2" => second_pdf }
        @stored = [1, 2].map { |slot| key_cert.reload.pdf_file_at(slot).blob }
      end

      it "replaces every slot, names the files and purges the old blobs once the job runs" do
        patch key_certification_path(key_cert), params: { "pdf_file_1" => second_pdf, "pdf_file_2" => third_pdf }
        perform_enqueued_jobs
        key_cert.reload
        expect([1, 2].map { |slot| key_cert.pdf_file_at(slot).blob.id }).not_to include(*@stored.map(&:id))
        expect(key_cert.pdf_file_2.blob.filename.to_s).to eq(
          "#{owner.name.parameterize}-worker-health-and-safety-awareness.pdf"
        )
        expect(@stored.map { |blob| ActiveStorage::Blob.exists?(blob.id) }).to eq([false, false])
      end

      it "replaces none of them when a later slot is refused, and tells the user which file" do
        rows = -> { [ActiveStorage::Blob.count, ActiveStorage::Attachment.count] }
        expect do
          patch key_certification_path(key_cert), params: { "pdf_file_1" => third_pdf, "pdf_file_2" => not_a_pdf },
            headers: { "HTTP_REFERER" => "http://www.example.com/x" }
        end.not_to change(&rows)
        perform_enqueued_jobs
        expect(flash[:alert]).to eq("The Worker health and safety awareness file must be a PDF file. " \
                                    "Delete it, then upload a PDF file instead.")
        key_cert.reload
        expect([1, 2].map { |slot| key_cert.pdf_file_at(slot).blob.id }).to eq(@stored.map(&:id))
        expect(ActiveStorage::Attachment.where(record: key_cert).count).to eq(2)
        @stored.each do |blob|
          expect(ActiveStorage::Blob.exists?(blob.id)).to be(true)
          expect(blob.service.exist?(blob.key)).to be(true)
        end
      end
    end

    context "when the new upload is refused" do
      let(:not_a_pdf) { fixture_file_upload(Rails.root.join("spec/support/assets/test.png"), "image/png") }

      before do
        log_in!(owner)
        patch key_certification_path(key_cert), params: { "pdf_file_1" => pdf }
        @stored = key_cert.reload.pdf_file_1.blob
      end

      it "keeps the stored file and tells the user (html)" do
        patch key_certification_path(key_cert), params: { "pdf_file_1" => not_a_pdf },
          headers: { "HTTP_REFERER" => "http://www.example.com/x" }
        perform_enqueued_jobs
        expect(response).to redirect_to("/x")
        expect(flash[:alert]).to include("must be a PDF file")
        expect(flash[:notice]).to be_nil
        expect(key_cert.reload.pdf_file_1.blob.id).to eq(@stored.id)
        expect(ActiveStorage::Blob.exists?(@stored.id)).to be(true)
        expect(@stored.service.exist?(@stored.key)).to be(true)
      end

      it "keeps the stored file and answers 422 (json)" do
        patch key_certification_path(key_cert, format: :json), params: { "pdf_file_1" => not_a_pdf }
        perform_enqueued_jobs
        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)["error"]).to include("must be a PDF file")
        expect(key_cert.reload.pdf_file_1.blob.id).to eq(@stored.id)
      end
    end

    context "when a stored file in another slot is not a PDF" do
      def store_without_validation(slot, content_type)
        blob = ActiveStorage::Blob.create_and_upload!(io: File.open(Rails.root.join("spec/support/assets/test.png")),
          filename: "old.png", content_type: content_type, identify: false)
        ActiveStorage::Attachment.create!(record: key_cert, name: "pdf_file_#{slot}", blob: blob)
      end

      before do
        log_in!(owner)
        store_without_validation(2, "image/jpeg")
        store_without_validation(5, "image/png")
      end

      it "names each slot to replace, keeps both stored files and saves nothing (html)" do
        patch key_certification_path(key_cert), params: { "pdf_file_1" => pdf },
          headers: { "HTTP_REFERER" => "http://www.example.com/x" }
        expect(response).to redirect_to("/x")
        expect(flash[:alert]).to include("The #{KeyCertification.file_label(2)} #{stored_slot_message}")
        expect(flash[:alert]).to include("The #{KeyCertification.file_label(5)} #{stored_slot_message}")
        key_cert.reload
        expect(key_cert.pdf_file_1).not_to be_attached
        expect(key_cert.pdf_file_2.content_type).to eq("image/jpeg")
        expect(key_cert.pdf_file_5.content_type).to eq("image/png")
      end

      it "names the slots in the 422 message (json)" do
        patch key_certification_path(key_cert, format: :json), params: { "pdf_file_1" => pdf }
        expect(response).to have_http_status(:unprocessable_content)
        expect(JSON.parse(response.body)["error"]).to include("The #{KeyCertification.file_label(2)} #{stored_slot_message}")
      end

      it "lets the owner upload once the named slots are deleted" do
        [2, 5].each { |slot| delete destroy_pdf_key_certification_path(key_cert, file_number: slot) }
        patch key_certification_path(key_cert), params: { "pdf_file_1" => pdf }
        expect(key_cert.reload.pdf_file_1).to be_attached
      end
    end

    it "refuses another staff member or an admin with a clear message and saves nothing (html)" do
      [create(:user, :staff), create(:user, :admin)].each do |other|
        log_in!(other)
        patch key_certification_path(key_cert), params: { "pdf_file_1" => pdf },
          headers: { "HTTP_REFERER" => "http://www.example.com/x" }
        expect(response).to redirect_to("/x")
        expect(flash[:alert]).to eq(not_owner_message)
        expect(key_cert.reload.pdf_file_1).not_to be_attached
      end
    end

    it "refuses a non-owner with 403 and the message (json) and saves nothing" do
      log_in!(create(:user, :staff))
      patch key_certification_path(key_cert, format: :json), params: { "pdf_file_1" => pdf }
      expect(response).to have_http_status(:forbidden)
      expect(JSON.parse(response.body)["error"]).to include("can't change this certification")
      expect(key_cert.reload.pdf_file_1).not_to be_attached
    end

    it "gives the refusal in French" do
      log_in!(create(:user, :staff))
      patch key_certification_path(key_cert, locale: :fr), params: { "pdf_file_1" => pdf }
      expect(flash[:alert]).to include("Vous ne pouvez pas modifier cette certification")
    end

    it "answers 404 for an unknown record" do
      log_in!(owner)
      patch key_certification_path(0), params: { "pdf_file_1" => pdf }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "DELETE destroy_pdf", mutant_expression: "KeyCertificationsController#destroy_pdf" do
    before do
      key_cert.pdf_file_3.attach(io: File.open(Rails.root.join("spec/support/assets/RepoFile1.pdf")), filename: "a.pdf", content_type: "application/pdf")
    end

    it "purges the file for the owner with a notice" do
      log_in!(owner)
      delete destroy_pdf_key_certification_path(key_cert, file_number: 3)
      expect(flash[:notice]).to eq("Successfully deleted certification")
      expect(key_cert.reload.pdf_file_3).not_to be_attached
    end

    it "alerts when the slot is empty" do
      log_in!(owner)
      delete destroy_pdf_key_certification_path(key_cert, file_number: 4)
      expect(flash[:alert]).to eq("Couldn't find attached file")
    end

    it "refuses a non-owner admin or staff member with a message and keeps the file (html)" do
      [create(:user, :admin), create(:user, :staff)].each do |other|
        log_in!(other)
        delete destroy_pdf_key_certification_path(key_cert, file_number: 3),
          headers: { "HTTP_REFERER" => "http://www.example.com/x" }
        expect(response).to redirect_to("/x")
        expect(flash[:alert]).to eq(not_owner_message)
        expect(flash[:notice]).to be_nil
        expect(key_cert.reload.pdf_file_3).to be_attached
      end
    end

    it "refuses a non-owner with 403 and the message (json) and keeps the file" do
      log_in!(create(:user, :staff))
      delete destroy_pdf_key_certification_path(key_cert, file_number: 3, format: :json)
      expect(response).to have_http_status(:forbidden)
      expect(JSON.parse(response.body)["error"]).to include("can't change this certification")
      expect(key_cert.reload.pdf_file_3).to be_attached
    end

    it "alerts instead of failing for a file number outside the ten slots" do
      log_in!(owner)
      [99, 0, -1].each do |number|
        delete destroy_pdf_key_certification_path(key_cert, file_number: number)
        expect(response).to have_http_status(:found)
        expect(flash[:alert]).to eq("Couldn't find attached file")
      end
      expect(key_cert.reload.pdf_file_3).to be_attached
    end
  end
end
