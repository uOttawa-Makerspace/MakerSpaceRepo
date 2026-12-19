require "rails_helper"

RSpec.describe KeyCertification, type: :model do
  describe "Associations" do
    context "belongs_to" do
      it { should belong_to(:user).without_validating_presence }
    end
  end

  describe "Validations" do
    before :each do
      @user = create(:user, :staff)
    end

    context "user validations" do
      it "should be valid since user is present" do
        sc = build(:key_certification, user_id: @user.id)
        expect(sc.valid?).to be_truthy
      end

      it "should be invalid since user is not present" do
        sc = build(:key_certification, user: nil)
        expect(sc.valid?).to be_falsey
      end
    end

    context "file validations" do
      it "should be valid since all files are pdf files" do
        sc = build(:key_certification, user_id: @user.id)
        (1..KeyCertification::TOTAL_NUMBER_OF_FILES).each do |i|
          pdf_file =
            fixture_file_upload(
              Rails.root.join("spec/support/assets", "RepoFile1.pdf"),
              "application/pdf"
            )
          sc.send("pdf_file_#{i}").attach(pdf_file)
        end
        expect(sc.valid?).to be_truthy
      end

      it "should be invalid since one file is not a pdf" do
        sc = build(:key_certification, user_id: @user.id)
        png_file =
          fixture_file_upload(
            Rails.root.join("spec/support/assets", "avatar.png"),
            "image/png"
          )
        sc.send("pdf_file_1").attach(png_file)
        expect(sc.valid?).to be_falsey
      end
    end
  end

  describe "Methods" do
    before :each do
      @user = create(:user, :staff, name: "John Doe")
      @key_cert = create(:key_certification, user_id: @user.id)
    end

    context ".file_label" do
      it "is the file name with spaces, as the forms showed it before" do
        labels = (1..KeyCertification::TOTAL_NUMBER_OF_FILES).map { |i| KeyCertification.file_label(i) }
        expect(labels).to eq(KeyCertification::FILE_NAMES.map { |name| name.gsub("-", " ").humanize })
        expect(labels.first(2)).to eq(["Whmis", "Worker health and safety awareness"])
      end
    end

    context "#generate_filename" do
      it "should return the right filename" do
        expect(@key_cert.generate_filename(1)).to eq("john-doe-WHMIS.pdf")
      end
    end

    context "#pdf_file_at" do
      it "returns the attachment of each of the ten slots and nil for any other number" do
        (1..10).each { |i| expect(@key_cert.pdf_file_at(i)).to eq(@key_cert.send("pdf_file_#{i}")) }
        [0, 11, -1, nil].each { |i| expect(@key_cert.pdf_file_at(i)).to be_nil }
      end
    end

    context "#attach_pdf_file" do
      it "should attach the file" do
        pdf_file =
          fixture_file_upload(
            Rails.root.join("spec/support/assets", "RepoFile1.pdf"),
            "application/pdf"
          )
        @key_cert.attach_pdf_file(1, pdf_file)

        expect(@key_cert.send("pdf_file_1").blob.filename).to eq(
          "john-doe-WHMIS.pdf"
        )
      end
    end

    context "#attach_pdf_file with a refused upload" do
      it "returns false, explains why and keeps the stored file" do
        pdf = fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile1.pdf"), "application/pdf")
        png = fixture_file_upload(Rails.root.join("spec/support/assets/test.png"), "image/png")
        expect(@key_cert.attach_pdf_file(1, pdf)).to be(true)
        stored = @key_cert.pdf_file_1.blob
        expect(@key_cert.attach_pdf_file(1, png)).to be(false)
        expect(@key_cert.errors[:base]).to eq(
          ["The Whmis file must be a PDF file. Delete it, then upload a PDF file instead."]
        )
        expect(@key_cert.reload.pdf_file_1.blob).to eq(stored)
      end
    end

    context "#attach_pdf_uploads inside a caller's transaction" do
      let(:pdf) { fixture_file_upload(Rails.root.join("spec/support/assets/RepoFile1.pdf"), "application/pdf") }
      let(:png) { fixture_file_upload(Rails.root.join("spec/support/assets/test.png"), "image/png") }

      def uploads(slots)
        slots.with_indifferent_access
      end

      before { @key_cert.attach_pdf_uploads(uploads("pdf_file_1" => pdf, "pdf_file_2" => pdf)) }

      it "replaces none of the slots when a later one is refused and the caller commits" do
        stored = [1, 2].map { |slot| @key_cert.pdf_file_at(slot).blob }
        rows = -> { [ActiveStorage::Blob.count, ActiveStorage::Attachment.count] }
        expect do
          KeyCertification.transaction do
            expect(@key_cert.attach_pdf_uploads(uploads("pdf_file_1" => pdf, "pdf_file_2" => png))).to be(false)
          end
        end.not_to change(&rows)
        perform_enqueued_jobs
        expect([1, 2].map { |slot| @key_cert.reload.pdf_file_at(slot).blob }).to eq(stored)
        expect(stored.map { |blob| blob.service.exist?(blob.key) }).to eq([true, true])
      end

      it "purges the replaced blobs only after the caller's transaction commits" do
        stored = [1, 2].map { |slot| @key_cert.pdf_file_at(slot).blob }
        KeyCertification.transaction do
          expect(@key_cert.attach_pdf_uploads(uploads("pdf_file_1" => pdf))).to be(true)
          perform_enqueued_jobs
          expect(ActiveStorage::Blob.exists?(stored.first.id)).to be(true)
        end
        perform_enqueued_jobs
        expect(ActiveStorage::Blob.exists?(stored.first.id)).to be(false)
      end

      it "never purges the replaced blobs when the caller's transaction rolls back" do
        stored = @key_cert.pdf_file_1.blob
        KeyCertification.transaction do
          @key_cert.attach_pdf_uploads(uploads("pdf_file_1" => pdf))
          raise ActiveRecord::Rollback
        end
        perform_enqueued_jobs
        expect(ActiveStorage::Blob.exists?(stored.id)).to be(true)
        expect(stored.service.exist?(stored.key)).to be(true)
      end
    end

    context "#get_key_certs_attached" do
      it "should get the number of key certifications attached" do
        pdf_file =
          fixture_file_upload(
            Rails.root.join("spec/support/assets", "RepoFile1.pdf"),
            "application/pdf"
          )
        (1..3).each { |i| @key_cert.send("pdf_file_#{i}").attach(pdf_file) }
        expect(@key_cert.get_key_certs_attached).to eq(3)
      end
    end

    context "#get_supervisor_certs_attached" do
      it "should return 0" do
        pdf_file =
          fixture_file_upload(
            Rails.root.join("spec/support/assets", "RepoFile1.pdf"),
            "application/pdf"
          )
        (1..3).each { |i| @key_cert.send("pdf_file_#{i}").attach(pdf_file) }
        expect(@key_cert.get_supervisor_certs_attached).to eq(0)
      end

      it "should return 1" do
        pdf_file =
          fixture_file_upload(
            Rails.root.join("spec/support/assets", "RepoFile1.pdf"),
            "application/pdf"
          )
        @key_cert.send(
          "pdf_file_#{KeyCertification::NUMBER_OF_STAFF_FILES + 1}"
        ).attach(pdf_file)
        expect(@key_cert.get_supervisor_certs_attached).to eq(1)
      end
    end
  end
end
