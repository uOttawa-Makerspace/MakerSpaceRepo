# frozen_string_literal: true

require "rails_helper"

RSpec.describe RemovableAttachments, type: :model do
  describe ".ticked_ids" do
    it "reads ids from a comma-joined value and from a list" do
      expect(described_class.ticked_ids("3,4,")).to eq([3, 4])
      expect(described_class.ticked_ids(%w[3 4])).to eq([3, 4])
      expect(described_class.ticked_ids([" 5 , 6", ""])).to eq([5, 6])
    end

    it "gives no ids for nothing ticked" do
      expect(described_class.ticked_ids(nil)).to eq([])
      expect(described_class.ticked_ids("")).to eq([])
      expect(described_class.ticked_ids(",")).to eq([])
    end
  end

  describe "#remove_ticked" do
    let(:task) { create(:volunteer_task) }
    let!(:ticked) { create(:photo, volunteer_task: task) }
    let!(:kept) { create(:photo, volunteer_task: task) }

    it "removes only the record's own ticked photos" do
      elsewhere = create(:photo, volunteer_task: create(:volunteer_task))
      task.remove_ticked(:photos, "#{ticked.id},#{elsewhere.id},")
      expect(task.photos.reload).to contain_exactly(kept)
      expect(Photo.exists?(elsewhere.id)).to be(true)
    end

    it "keeps every photo when the surrounding transaction rolls back" do
      VolunteerTask.transaction do
        task.remove_ticked(:photos, [ticked.id.to_s])
        raise ActiveRecord::Rollback
      end
      expect(task.photos.reload).to contain_exactly(ticked, kept)
      expect(ticked.reload.image).to be_attached
    end

    it "deletes a removed photo's stored file once the transaction has committed" do
      blob = ticked.image.blob
      perform_enqueued_jobs { task.remove_ticked(:photos, ticked.id.to_s) }
      expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
    end
  end

  describe "#remove_ticked on attachments" do
    let(:proposal) { create(:project_proposal) }

    def attach_file(record, name)
      record.project_files.attach(io: StringIO.new(name), filename: name, content_type: "text/plain")
      record.project_files.attachments.max_by(&:id)
    end

    it "removes the ticked attachment and keeps a stored file another record still uses" do
      ticked = attach_file(proposal, "a.txt")
      other = create(:project_proposal)
      other.project_files.attach(ticked.blob)
      perform_enqueued_jobs { proposal.remove_ticked(:project_files_attachments, [ticked.id]) }
      expect(proposal.reload.project_files).not_to be_attached
      expect(other.reload.project_files.first.download).to eq("a.txt")
    end
  end
end
