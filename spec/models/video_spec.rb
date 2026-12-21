require "rails_helper"

RSpec.describe Video, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:proficient_project).without_validating_presence }
    end

    context "has_one_attached" do
      it "has video attached" do
        video = create(:video, :with_video)
        expect(video.video).to be_attached
      end

      it "invalid image attached" do
        video = build(:video, :with_invalid_video)
        expect(video.valid?).to be_falsey
      end
    end
  end

  describe "Scopes" do
    before(:each) do
      3.times { create(:video, processed: true) }
      4.times { create(:video) }
    end

    context "#processed" do
      it "should return processed videos" do
        expect(Video.processed.count).to eq(3)
      end
    end
  end

  describe "parent" do
    it "is valid with a project that is not saved yet" do
      expect(build(:video)).to be_valid
    end

    it "is valid with a module that is not saved yet" do
      expect(build(:video, proficient_project: nil, learning_module: build(:learning_module))).to be_valid
    end

    it "needs exactly one parent" do
      none = build(:video, proficient_project: nil)
      both = build(:video, learning_module: build(:learning_module))
      message = ["A video belongs to either a proficient project or a learning module"]
      expect([none, both].map { |video| video.tap(&:validate).errors.full_messages }).to eq([message, message])
    end
  end

  describe "#remove_file" do
    it "takes one file away, keeps the video and answers true while other files remain" do
      video = create(:video, :with_video)
      video.video.attach(FilesTestHelper.mp4)

      expect(video.remove_file(video.video.first.id)).to be(true)
      expect(video.reload.video.count).to eq(1)
    end

    it "deletes the video row with its last file and answers true" do
      video = create(:video, :with_video)

      expect(video.remove_file(video.video.first.id)).to be(true)
      expect(Video.exists?(video.id)).to be(false)
    end

    it "answers false and keeps the file when the row cannot be deleted" do
      video = create(:video, :with_video)
      allow(video).to receive(:destroy).and_return(false)

      expect(video.remove_file(video.video.first.id)).to be(false)
      expect(video.reload.video.count).to eq(1)
    end

    it "refuses a file that belongs to another video" do
      other = create(:video, :with_video)

      expect { create(:video, :with_video).remove_file(other.video.first.id) }
        .to raise_error(ActiveRecord::RecordNotFound)
      expect(other.reload.video.count).to eq(1)
    end
  end
end
