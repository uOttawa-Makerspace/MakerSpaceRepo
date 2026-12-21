# frozen_string_literal: true

require "rails_helper"

# Every attachment without a size rule of its own is capped by the size of its kind: images 10 MB, documents
# and job files 200 MB, learning-module videos 1 GB. The cap applies to files uploaded in this save; a record
# already holding a larger file stays saveable. Blob sizes are set in memory, so no big file is written.
RSpec.describe "Upload size caps" do
  include ContentSpecHelpers

  png = ["\x89PNG\r\n\x1a\n".b + ("\x00" * 40), "image/png"]
  pdf = ["%PDF-1.4\n%%EOF\n", "application/pdf"]
  mp4 = ["\x00\x00\x00\x18ftypmp42".b + ("\x00" * 40), "video/mp4"]

  slot = ->(number) { :"pdf_file_#{number}" }
  image = SniffedUploadValidation::IMAGE_MAX_SIZE
  document = SniffedUploadValidation::DOCUMENT_MAX_SIZE
  video = SniffedUploadValidation::VIDEO_MAX_SIZE

  it "names the three sizes" do
    expect([image, document, video]).to eq([10.megabytes, 200.megabytes, 1.gigabyte])
    expect(Photo::MAX_IMAGE_SIZE).to eq(image)
  end

  def upload_for(kind, name)
    content, type = kind
    content_named_upload(name, content: content, type: type)
  end

  def pending_blobs(record, attachment)
    change = record.attachment_changes[attachment.to_s]
    change.respond_to?(:blobs) ? change.blobs : [change.blob]
  end

  def with_pending_size(record, attachment, size)
    pending_blobs(record, attachment).each { |blob| blob.byte_size = size }
    record
  end

  [
    ["Question#images", image, png, :images, "a.png", -> { create(:question) }],
    ["DesignDay#floorplans", image, png, :floorplans, "a.png", -> { create(:design_day) }],
    ["ProjectProposal#photos", image, png, :photos, "a.png", -> { create(:project_proposal) }],
    ["LearningModule#project_files", document, pdf, :project_files, "a.pdf", -> { create(:learning_module) }],
    ["LearningModule#videos", video, mp4, :videos, "a.mp4", -> { create(:learning_module) }],
    ["JobOrder#user_files", document, pdf, :user_files, "a.pdf", -> { create(:job_order) }],
    ["JobOrder#staff_files", document, pdf, :staff_files, "a.pdf", -> { create(:job_order) }],
    ["JobTask#user_files", document, pdf, :user_files, "a.pdf", -> { create(:job_task) }],
    ["JobTask#staff_files", document, pdf, :staff_files, "a.pdf", -> { create(:job_task) }],
    ["JobTaskOption#option_file", document, pdf, :option_file, "a.pdf", -> { create(:job_task_option) }],
    ["JobService#files", document, pdf, :files, "a.pdf", -> { create(:job_service) }],
    ["OrderItem#files", document, pdf, :files, "a.pdf", -> { create(:order_item) }],
    ["JobOption#files", document, pdf, :files, "a.pdf", -> { create(:job_option) }],
    ["KeyCertification#pdf_file_1", document, pdf, slot.call(1), "a.pdf", -> { create(:key_certification) }],
    ["KeyCertification#pdf_file_10", document, pdf, slot.call(10), "a.pdf", -> { create(:key_certification) }]
  ].each do |label, cap, kind, attachment, filename, build|
    describe label do
      let(:record) { instance_exec(&build) }
      let(:upload) { upload_for(kind, filename) }

      def many?(record, attachment) = record.class.reflect_on_attachment(attachment).macro == :has_many_attached

      def assign(record, attachment, upload)
        record.assign_attributes(attachment => many?(record, attachment) ? [upload] : upload)
      end

      def stored_blobs(record, attachment)
        attached = record.reload.public_send(attachment)
        many?(record, attachment) ? attached.blobs : [attached.blob]
      end

      it "refuses a new file over the cap with the too-large message" do
        assign(record, attachment, upload)
        with_pending_size(record, attachment, cap + 1)
        I18n.with_locale(:en) do
          expect(record).not_to be_valid
          expect(record.errors[attachment].join).to include("#{filename} is too large (maximum is")
        end
      end

      it "accepts a new file exactly at the cap" do
        assign(record, attachment, upload)
        with_pending_size(record, attachment, cap)
        expect(record).to be_valid
      end

      it "stays saveable when it already stores a file over the cap" do
        assign(record, attachment, upload)
        record.save!
        stored_blobs(record, attachment).each { |blob| blob.update!(byte_size: cap * 3) }
        record.reload
        expect(record).to be_valid
        expect(record.save).to be(true)
      end
    end
  end
end
