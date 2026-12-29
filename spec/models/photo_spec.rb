require "rails_helper"

RSpec.describe Photo, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:repository).without_validating_presence }
      it { should belong_to(:proficient_project).without_validating_presence }
      it { should belong_to(:project_proposal).without_validating_presence }
    end

    context "has_one_attached" do
      it "has video attached" do
        photo = create(:photo)
        expect(photo.image).to be_attached
      end

      it "invalid image attached" do
        photo = build(:photo, :with_invalid_image)
        expect(photo.valid?).to be_falsey
      end
    end
  end

  # M67: the upload allow-list is pinned by content, not by one fake file.
  describe "image content-type allow-list" do
    def photo_with(name, type, bytes)
      build(:photo, image: FilesTestHelper.send(:in_memory, name, type, bytes))
    end

    it "accepts jpeg, png, gif and x-icon" do
      accepted = {
        "a.jpg" => ["image/jpeg", "\xFF\xD8\xFF\xE0\x00\x10JFIF\x00\x01#{"\x00" * 32}".b],
        "a.png" => ["image/png", File.binread(Rails.root.join("spec/support/assets/test.png"))],
        "a.gif" => ["image/gif", "GIF89a\x01\x00\x01\x00\x80\x00\x00#{"\x00" * 16}".b]
      }
      accepted.each do |name, (type, bytes)|
        photo = photo_with(name, type, bytes)
        expect(photo).to be_valid, "#{name} (#{photo.image.blob.content_type}): #{photo.errors.full_messages}"
      end
    end

    # ActiveStorage sniffs a real .ico as image/vnd.microsoft.icon, which is NOT
    # in the allow-list, so a real icon upload is refused; only a blob already typed
    # image/x-icon (identify: false) passes.
    it "accepts a blob typed image/x-icon and refuses a sniffed .ico" do
      ico = "\x00\x00\x01\x00\x01\x00\x10\x10#{"\x00" * 24}".b
      typed = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(ico), filename: "a.ico",
                                                     content_type: "image/x-icon", identify: false)
      expect(build(:photo, image: typed)).to be_valid
      expect(photo_with("a.ico", "image/x-icon", ico)).not_to be_valid
    end

    it "refuses text/html, application/pdf and svg uploads" do
      refused = {
        "page.html" => ["text/html", "<html><script>alert(1)</script></html>".b],
        "doc.pdf" => ["application/pdf", File.binread(Rails.root.join("spec/support/assets/RepoFile1.pdf"))],
        "pic.svg" => ["image/svg+xml", "<svg xmlns='http://www.w3.org/2000/svg'><script>1</script></svg>".b]
      }
      refused.each do |name, (type, bytes)|
        photo = photo_with(name, type, bytes)
        expect(photo).not_to be_valid, "#{name} (#{photo.image.blob.content_type}) should be refused"
        expect(photo.errors[:image]).to be_present
      end
    end
  end

  def upload(name, bytes, type = "image/png")
    file = Tempfile.new(["upload", File.extname(name)])
    file.binmode
    file.write(bytes)
    file.rewind
    Rack::Test::UploadedFile.new(file.path, type, true, original_filename: name)
  end

  let(:png) { File.binread(Rails.root.join("spec/support/assets/test.png")) }

  describe ".create_from_upload!" do
    let(:project) { create(:proficient_project) }
    let(:long_name) { "#{"n" * 70}.png" }
    let(:shown_name) { long_name.truncate(60) }

    it "stores the picture with its measured size on the owner" do
      sent = upload("plan.png", png)
      width, height = FastImage.size(sent.tempfile)

      photo = Photo.create_from_upload!(sent, proficient_project_id: project.id)

      expect(photo.reload).to have_attributes(width: width, height: height, proficient_project_id: project.id)
      expect(photo.image.filename.to_s).to eq("plan.png")
    end

    it "refuses an unreadable file by its shortened name" do
      expected = I18n.t("activerecord.errors.models.photo.unreadable", filename: shown_name)

      expect { Photo.create_from_upload!(upload(long_name, "not a picture"), proficient_project_id: project.id) }
        .to raise_error(Photo::Refused, expected)
      expect(Photo.count).to eq(0)
    end

    it "refuses a picture the record does not take, with its shortened name and the reason" do
      # A one pixel bitmap: the file header, the picture header, then nothing but zeros.
      header = [0x3A, 0, 0, 0, 0, 0, 0, 0, 0x36, 0, 0, 0, 0x28, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0x18, 0]
      bitmap = "BM#{header.pack("C*")}#{"\x00" * 28}".b

      expect { Photo.create_from_upload!(upload(long_name, bitmap, "image/bmp"), proficient_project_id: project.id) }
        .to raise_error(Photo::Refused) { |error| expect(error.message).to start_with("#{shown_name}: Image ") }
      expect(Photo.count).to eq(0)
    end
  end

  describe ".create_from_uploads!" do
    it "stores one photo for each file on the owner" do
      project = create(:proficient_project)

      Photo.create_from_uploads!([upload("a.png", png), upload("b.png", png)], proficient_project_id: project.id)

      expect(project.photos.reload.map { |photo| photo.image.filename.to_s }).to eq(%w[a.png b.png])
    end
  end

  describe "#image_changing?", mutant_expression: ["Photo#image_changing?", "Photo#image_within_size_limit"] do
    let!(:earlier) { create(:photo) }
    let(:photo) { create(:photo) }

    # A picture stored before the list of types was enforced.
    def make_legacy(record)
      record.image.blob.update_columns(content_type: "text/plain")
    end

    def reattach(record, blob)
      record.image = blob.signed_id
      record.valid?
      record.errors[:image]
    end

    it "saves a photo whose picture is not touched, whatever its type" do
      make_legacy(photo)
      expect(Photo.find(photo.id)).to be_valid
    end

    it "asks for a picture when it is taken away" do
      record = Photo.find(photo.id)
      record.image = nil
      expect(record).not_to be_valid
      expect(record.errors.details[:image].map { |detail| detail[:error] }).to eq([:blank])
    end

    it "does not check again the blob already attached" do
      make_legacy(photo)
      expect(reattach(Photo.find(photo.id), photo.image.blob)).to be_empty
    end

    it "checks a different blob that is already stored" do
      other = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("text"), filename: "a.txt")
      expect(reattach(Photo.find(photo.id), other)).to be_present
    end

    it "checks a stored blob attached to a new photo, and a new upload" do
      other = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("text"), filename: "a.txt")
      expect(reattach(Photo.new, other)).to be_present
      expect(build(:photo, :with_invalid_image)).not_to be_valid
    end
  end

  describe "#image_within_size_limit" do
    it "takes a picture of the largest size and refuses one byte more, naming the limit" do
      stub_const("Photo::MAX_IMAGE_SIZE", png.bytesize)
      expect(build(:photo, image: upload("a.png", png))).to be_valid

      stub_const("Photo::MAX_IMAGE_SIZE", png.bytesize - 1)
      photo = build(:photo, image: upload("a.png", png))
      expect(photo).not_to be_valid
      limit = ActiveSupport::NumberHelper.number_to_human_size(png.bytesize - 1)
      expect(photo.errors.where(:image, :too_large).map { |error| error.options[:max_size] }).to eq([limit])
      expect(photo.errors.full_messages.to_sentence).to include(limit)
    end
  end
end
