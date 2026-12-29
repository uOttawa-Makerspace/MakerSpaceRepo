require 'rails_helper'

RSpec.describe LearningModule, type: :model do
  describe 'Association' do
    context 'has_many' do
      it { should have_many_attached(:photos) }
      it { should have_many_attached(:project_files) }
      it { should have_many_attached(:videos) }
      it { should have_one_attached(:scorm_package) }
    end

    context 'belongs_to' do
      it { should belong_to(:training).without_validating_presence }
    end
  end

  describe 'Validations' do
    context 'photos' do
      it 'accepts a new PNG photo' do
        learning_module = create(:learning_module)
        learning_module.photos.attach(io: File.open(Rails.root.join('spec/support/assets/avatar.png')),
                                      filename: 'avatar.png', content_type: 'image/png')
        expect(learning_module.reload.photos.count).to eq(1)
      end

      it 'keeps a module saveable with a photo of another type attached before uploads were checked' do
        learning_module = create(:learning_module)
        blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('tiff bytes'), filename: 'scan.tiff',
                                                      content_type: 'image/tiff', identify: false)
        ActiveStorage::Attachment.create!(record: learning_module, name: 'photos', blob: blob)

        learning_module.reload.title = 'Renamed'
        expect(learning_module.save).to be(true)
      end
    end

    context 'title' do
      subject { build :learning_module }
      it do
        should validate_presence_of(:title).with_message('A title is required.')
      end
      it 'is invalid with a duplicate title in the same training' do
        existing = create(:learning_module)
        duplicate =
          build(
            :learning_module,
            title: existing.title,
            training: existing.training
          )
        expect(duplicate).not_to be_valid
        expect(duplicate.errors[:title]).to include('Title already exists')
      end
      it 'is valid with a duplicate title in a different training' do
        existing = create(:learning_module)
        duplicate =
          build(
            :learning_module,
            title: existing.title,
            training: create(:training)
          )
        expect(duplicate).to be_valid
      end
    end

    context 'shortcut_name' do
      subject { build :learning_module }

      it 'strips, downcases and underscores on normalization' do
        lm = build(:learning_module, shortcut_name: '  Hello World  ')
        lm.valid?
        expect(lm.shortcut_name).to eq('hello_world')
      end

      it 'strips special characters on normalization' do
        lm = build(:learning_module, shortcut_name: 'hello!')
        lm.valid?
        expect(lm.shortcut_name).to eq('hello')
      end

      it 'validates uniqueness case-insensitively' do
        create(:learning_module, shortcut_name: 'hello')
        lm = build(:learning_module, shortcut_name: 'Hello')
        expect(lm).not_to be_valid
      end

      it 'stores a blank shortcut as nil, so several modules can have none' do
        first = create(:learning_module, shortcut_name: '')
        second = create(:learning_module, shortcut_name: '   ')
        expect([first.reload.shortcut_name, second.reload.shortcut_name]).to eq([nil, nil])
      end

      it 'saves a module without a shortcut next to an older one stored with an empty shortcut' do
        older = create(:learning_module)
        LearningModule.where(id: older.id).update_all("shortcut_name = ''") # as stored before blanks became nil
        expect(create(:learning_module, shortcut_name: nil).shortcut_name).to be_nil
        expect(older.reload.shortcut_name).to eq('')
      end
    end
  end

  describe '.find_by_shortcut!' do
    it 'finds the module by its normalised shortcut' do
      lm = create(:learning_module, shortcut_name: 'laser_101')
      expect(LearningModule.find_by_shortcut!(' Laser 101 ')).to eq(lm)
    end

    it 'matches no module without a shortcut for a value that is blank once normalised' do
      create(:learning_module, shortcut_name: nil)
      expect { LearningModule.find_by_shortcut!('---') }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'matches no module stored with an empty shortcut for a value that is blank once normalised' do
      older = create(:learning_module)
      LearningModule.where(id: older.id).update_all("shortcut_name = ''") # as stored before blanks became nil
      expect(LearningModule.connection.select_value("SELECT shortcut_name FROM learning_modules WHERE id = #{older.id}")).to eq('')
      ['---', ' ', ''].each do |value|
        expect { LearningModule.find_by_shortcut!(value) }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end
  end

  describe 'Model methods' do
    context '#capitalize_title' do
      it 'should capitalize the title' do
        pp = build(:learning_module, title: 'abc')
        pp.capitalize_title
        expect(pp.title).to eq('Abc')
      end

      it 'leaves a missing title missing' do
        learning_module = build(:learning_module, title: nil)
        learning_module.capitalize_title
        expect(learning_module.title).to be_nil
      end
    end

    context '#set_order' do
      it 'should set the order of the Learning Module' do
        expect(create(:learning_module).order).to eq(0)
        expect(create(:learning_module).order).to eq(1)
      end
    end
  end

  describe 'URLS in description' do
    before :each do
      @lm_with_link =
        create(
          :learning_module,
          description:
            'Description, description... https://en.wiki.makerepo.com/wiki/Virtual_Reality https://makerepo.com/ https://en.wiki.makerepo.com/wiki/Raspberry_Pi'
        )
      @lm_without_link = create(:learning_module, description: 'no link')
    end

    context '#extract_urls' do
      it 'should return all urls' do
        expect(@lm_with_link.extract_urls).to eq(
          %w[
            https://en.wiki.makerepo.com/wiki/Virtual_Reality
            https://makerepo.com/
            https://en.wiki.makerepo.com/wiki/Raspberry_Pi
          ]
        )
      end

      it 'should return []' do
        expect(@lm_without_link.extract_urls).to eq([])
      end
    end

    context '#extract_valid_urls' do
      it 'should return urls from wiki.makerepo' do
        expect(@lm_with_link.extract_valid_urls).to eq(
          %w[
            https://en.wiki.makerepo.com/wiki/Virtual_Reality
            https://en.wiki.makerepo.com/wiki/Raspberry_Pi
          ]
        )
      end

      it 'should return nil' do
        expect(@lm_without_link.extract_valid_urls).to eq([])
      end
    end
  end

  describe "Chunk 12: levels, ordering and SCORM state" do
    it "validates the level enum (nil raises nothing, bad value is invalid)" do
      expect(build(:learning_module, level: "Beginner")).to be_valid
      lm = LearningModule.new(title: "x", level: "bogus")
      expect(lm).not_to be_valid
      expect(lm.errors[:level]).to be_present
    end

    it "exposes the capitalised enum values" do
      expect(LearningModule.levels).to eq("general" => "General", "beginner" => "Beginner",
                                          "intermediate" => "Intermediate", "advanced" => "Advanced")
    end

    it "orders by the manual `order` column by default and appends new records at max+1" do
      a = create(:learning_module)
      b = create(:learning_module)
      expect(b.order).to eq(a.order + 1)
      b.update_columns(order: -1)
      expect(LearningModule.all.first).to eq(b)
    end

    it "orders by level with the ordered_by_level scope: general, beginner, intermediate, advanced" do
      %w[Advanced Intermediate General Beginner].each { |level| create(:learning_module, level: level, title: "#{level} one") }
      expect(LearningModule.unscope(:order).ordered_by_level.pluck(:level))
        .to eq(%w[general beginner intermediate advanced])
    end

    it "starts with scorm_status pending and no entry point" do
      lm = create(:learning_module)
      expect(lm.scorm_pending?).to be(true)
      expect(lm.scorm_entry_point).to be_nil
      expect(lm.scorm_ready?).to be(false)
    end

    it "scorm_enabled follows the attachment, also on a module just created with a package" do
      expect(create(:learning_module).scorm_enabled).to be(false)
      lm = create(:learning_module, :with_scorm_object)
      expect(lm.scorm_enabled).to be(true)
      expect(LearningModule.find(lm.id).scorm_enabled).to be(true)
    end

    it "scorm_enabled answers the assigned value over the attachment" do
      lm = create(:learning_module, :with_scorm_object)
      lm.scorm_enabled = "0"
      expect(lm.scorm_enabled).to be(false)
      expect(LearningModule.new(scorm_enabled: "1").scorm_enabled).to be(true)
    end

    it "destroys its tracks" do
      lm = create(:learning_module)
      create(:learning_module_track, learning_module: lm)
      expect { lm.destroy }.to change(LearningModuleTrack, :count).by(-1)
    end

    it "reads the title and description in the requested language, English when the French is blank" do
      lm = create(:learning_module, title: "Cutting", title_fr: "Découpe", description: "<p>Cut</p>", description_fr: " ")

      expect([lm.localized_title(:fr), lm.localized_title(:en)]).to eq(%w[Découpe Cutting])
      expect(lm.localized_description(:fr)).to eq("<p>Cut</p>")
    end
  end

  describe "#level_name" do
    it "is the stored level text, as the training levels are written" do
      expect(create(:learning_module, level: "Intermediate").level_name).to eq("Intermediate")
      expect(create(:learning_module, level: "General").level_name).to eq("General")
    end

    it "is nil for a module with no level yet" do
      expect(LearningModule.new(level: nil).level_name).to be_nil
    end
  end

  describe "the state of a SCORM extraction" do
    include ActiveSupport::Testing::TimeHelpers

    let(:now) { Time.zone.local(2027, 3, 1, 12, 0) }
    let(:lm) { create(:learning_module, :with_scorm_object) }

    def state(status, changed_at: now, error: nil, prefix: nil)
      lm.update!(scorm_status: status, scorm_status_changed_at: changed_at, scorm_error: error, scorm_prefix: prefix)
      lm.reload
    end

    around { |example| travel_to(now) { example.run } }

    describe "#scorm_stalled?" do
      it "is false for a module without a package, however old its status" do
        plain = create(:learning_module)
        plain.update!(scorm_status: :pending, 
scorm_status_changed_at: now - 1.day)

        expect(plain.reload.scorm_stalled?).to be(false)
      end

      it "is true for a pending or processing extraction with no status time" do
        expect([state(:pending, changed_at: nil).scorm_stalled?, state(:processing, changed_at: nil).scorm_stalled?])
          .to eq([true, true])
      end

      it "is true once a pending or processing extraction is older than 15 minutes, not before" do
        expect(state(:pending, changed_at: now - 15.minutes).scorm_stalled?).to be(false)
        expect(state(:pending, changed_at: now - 15.minutes - 1.second).scorm_stalled?).to be(true)
        expect(state(:processing, changed_at: now - 14.minutes).scorm_stalled?).to be(false)
        expect(state(:processing, changed_at: now - 16.minutes).scorm_stalled?).to be(true)
      end

      it "is false for a ready or failed extraction, however old" do
        expect(state(:ready, changed_at: now - 1.day).scorm_stalled?).to be(false)
        expect(state(:failed, changed_at: now - 1.day).scorm_stalled?).to be(false)
      end
    end

    describe "#scorm_problem" do
      it "is nil without a package" do
        plain = create(:learning_module)
        plain.update!(scorm_status: :failed, scorm_error: "broken")

        expect(plain.reload.scorm_problem).to be_nil
      end

      it "is the reason of a failed extraction, or a standard sentence when there is none" do
        expect(state(:failed, error: "no imsmanifest.xml found").scorm_problem).to eq("no imsmanifest.xml found")
        expect(state(:failed, error: "").scorm_problem).to eq("The package could not be processed.")
        expect(state(:failed, error: nil).scorm_problem).to eq("The package could not be processed.")
      end

      it "says the extraction did not finish when it is stalled" do
        expect(state(:processing, changed_at: now - 1.hour).scorm_problem)
          .to eq("Extraction did not finish. The background worker may not be running.")
      end

      it "is nil while an extraction is recent or done" do
        expect(state(:pending).scorm_problem).to be_nil
        expect(state(:processing).scorm_problem).to be_nil
        expect(state(:ready).scorm_problem).to be_nil
      end
    end

    describe "#scorm_trackable?" do
      it "needs both a package and an extracted prefix" do
        expect(state(:ready, prefix: "scorm/x").scorm_trackable?).to be(true)
        expect(state(:pending, prefix: "scorm/x").scorm_trackable?).to be(true)
        expect(state(:ready, prefix: nil).scorm_trackable?).to be(false)
        expect(state(:ready, prefix: "").scorm_trackable?).to be(false)

        plain = create(:learning_module)
        plain.update!(scorm_prefix: "scorm/x")
        expect(plain.reload.scorm_trackable?).to be(false)
      end
    end

    describe "#scorm_retryable?" do
      it "is true for a failed or a stalled extraction with a package" do
        expect(state(:failed).scorm_retryable?).to be(true)
        expect(state(:pending, changed_at: now - 1.hour).scorm_retryable?).to be(true)
      end

      it "is false for a recent or finished one, and without a package" do
        expect(state(:pending).scorm_retryable?).to be(false)
        expect(state(:processing).scorm_retryable?).to be(false)
        expect(state(:ready, changed_at: now - 1.day).scorm_retryable?).to be(false)

        plain = create(:learning_module)
        plain.update!(scorm_status: :failed)
        expect(plain.reload.scorm_retryable?).to be(false)
      end
    end

    describe "#retry_scorm_extraction" do
      it "starts again: pending, no error, a fresh status time, and one extraction queued" do
        state(:failed, changed_at: now - 1.hour, error: "no imsmanifest.xml found")

        expect { expect(lm.retry_scorm_extraction).to be(true) }.to have_enqueued_job(ExtractScormJob).with(lm.id).once

        lm.reload
        expect([lm.scorm_status, lm.scorm_error, lm.scorm_status_changed_at]).to eq(["pending", nil, now])
      end

      it "refuses and changes nothing for an extraction that is recent or done" do
        state(:ready, changed_at: now - 1.hour, prefix: "scorm/x")

        expect { expect(lm.retry_scorm_extraction).to be(false) }.not_to have_enqueued_job(ExtractScormJob)

        lm.reload
        expect([lm.scorm_status, lm.scorm_status_changed_at, lm.scorm_prefix]).to eq(["ready", now - 1.hour, "scorm/x"])

        state(:pending, changed_at: now - 1.minute, prefix: "scorm/x")

        expect { expect(lm.retry_scorm_extraction).to be(false) }.not_to have_enqueued_job(ExtractScormJob)

        lm.reload
        expect([lm.scorm_status, lm.scorm_status_changed_at]).to eq(["pending", now - 1.minute])
      end
    end
  end

  describe "the address of a package file",
    mutant_expression: ["LearningModule#scorm_version", "LearningModule#scorm_launch_path",
                        "LearningModule#scorm_asset_key"] do
    let(:version) { "6f9619ff-8b86-4d01-b42d-00cf4fc964ff" }

    it "has the version of the unpacked files in front" do
      lm = LearningModule.new(scorm_prefix: "scorm/learning_modules/test_1_#{version}", scorm_entry_point: "a.html")

      expect(lm.scorm_launch_path).to eq("#{version}/a.html")
    end

    it "has no version without unpacked files" do
      expect(LearningModule.new.scorm_version).to be_nil
    end

    it "takes the requested path as it is when the files' folder has no version" do
      lm = LearningModule.new(scorm_prefix: "scorm/learning_modules/1")

      expect(lm.scorm_asset_key("/a.html")).to eq("scorm/learning_modules/1//a.html")
    end
  end

  describe "#process_scorm_package" do
    include ActiveJob::TestHelper

    it "queues one extraction for a package uploaded with the save, and acts once per save" do
      lm = build(:learning_module, :with_scorm_object)
      lm.save!

      allow(Rails.logger).to receive(:info).and_call_original

      expect { lm.process_scorm_package }.to have_enqueued_job(ExtractScormJob).with(lm.id).once
      expect { lm.process_scorm_package }.not_to have_enqueued_job
      expect(Rails.logger).to have_received(:info).with("Queued SCORM extract for learning module #{lm.id}").once
    end

    it "does nothing for a save that left the package alone" do
      lm = create(:learning_module, :with_scorm_object)
      lm.process_scorm_package
      lm = LearningModule.find(lm.id)
      lm.update!(description: "changed")

      expect { lm.process_scorm_package }.not_to have_enqueued_job
    end

    it "queues the purge of the extracted files when the package was removed, and acts once per save" do
      lm = create(:learning_module, :with_scorm_object)
      lm.scorm_package_files.attach(io: StringIO.new("<p>x</p>"), filename: "index.html", content_type: "text/html")
      lm = LearningModule.find(lm.id)
      lm.update!(scorm_package: nil)

      expect { lm.process_scorm_package }.to have_enqueued_job(ActiveStorage::PurgeJob).once
      expect { lm.process_scorm_package }.not_to have_enqueued_job
      expect(ExtractScormJob).not_to have_been_enqueued
    end
  end

  describe "#photos_in_upload_order" do
    def photo(name = "avatar.png")
      { io: File.open(Rails.root.join("spec/support/assets/avatar.png")), filename: name, content_type: "image/png" }
    end

    it "lists stored photos by attachment id, whatever order the database returns them in" do
      lm = create(:learning_module)
      %w[first.png second.png third.png].each { |name| lm.photos.attach(photo(name)) }
      lm = LearningModule.find(lm.id)
      lm.association(:photos_attachments).load_target.reverse!

      expect(lm.photos_in_upload_order.map { |a| a.filename.to_s }).to eq(%w[first.png second.png third.png])
      expect(lm.photos_in_upload_order.map(&:id)).to eq(lm.photos_in_upload_order.map(&:id).sort)
    end

    it "lists photos that are not saved yet in the order they were sent" do
      lm = build(:learning_module)
      lm.photos.attach(photo("one.png"))
      lm.photos.attach(photo("two.png"))

      expect(lm.photos_in_upload_order.map { |a| a.filename.to_s }).to eq(%w[one.png two.png])
    end
  end

  describe ".preload_content_attachments" do
    let(:names) { %i[photos_attachments videos_attachments project_files_attachments] }

    def upload(name, type) = { io: StringIO.new("data"), filename: name, content_type: type }

    it "loads photos, videos and project files with their blobs for modules without a package, not the packaged ones" do
      plain = create(:learning_module)
      plain.photos.attach(io: File.open(Rails.root.join("spec/support/assets/avatar.png")),
                          filename: "a.png", content_type: "image/png")
      plain.videos.attach(upload("v.mp4", "video/mp4"))
      plain.project_files.attach(upload("p.txt", "text/plain"))
      plain = LearningModule.find(plain.id)
      packaged = LearningModule.find(create(:learning_module, :with_scorm_object).id)

      described_class.preload_content_attachments([plain, packaged])

      expect(names.map { |name| packaged.association(name).loaded? }).to eq([false, false, false])
      queries = count_queries do
        [plain.photos, plain.videos, plain.project_files].flat_map do |files|
          files.attachments.map { |attachment| attachment.blob.filename.to_s }
        end
      end
      expect(queries).to eq(0)
    end
  end

  describe "#set_order" do
    it "puts each new module one after the last, starting at 0" do
      orders = Array.new(3) { create(:learning_module).order }

      expect(orders).to eq([0, 1, 2])
    end
  end

  describe "title uniqueness" do
    it "lets two modules of one training have different titles" do
      training = create(:training)
      create(:learning_module, training: training, title: "Laser basics")

      expect(build(:learning_module, training: training, title: "Laser safety")).to be_valid
    end

    it "refuses a title that is taken once its first letter is a capital" do
      training = create(:training)
      create(:learning_module, training: training, title: "Soldering basics")
      twin = build(:learning_module, training: training, title: "soldering basics")

      expect(twin.save).to be(false)
      expect(twin.errors[:title]).to include("Title already exists")
    end

    it "refuses renaming a module to a taken title typed with a small letter" do
      training = create(:training)
      create(:learning_module, training: training, title: "Soldering basics")
      other = create(:learning_module, training: training, title: "Drilling")

      expect(other.update(title: "soldering basics")).to be(false)
      expect(other.reload.title).to eq("Drilling")
    end

    it "allows titles that differ in the case of another letter" do
      training = create(:training)
      create(:learning_module, training: training, title: "Soldering basics")

      expect(create(:learning_module, training: training, title: "soldering Basics").title).to eq("Soldering Basics")
    end

    it "says a title is required when there is none" do
      learning_module = build(:learning_module, title: nil)

      expect(learning_module.save).to be(false)
      expect(learning_module.errors[:title]).to include("A title is required.")
    end

    it "leaves a title stored with a small letter alone when something else is saved" do
      training = create(:training)
      create(:learning_module, training: training, title: "Soldering basics")
      old = create(:learning_module, training: training, title: "Drilling")
      old.update_columns(title: "soldering basics")

      expect(old.reload.update(description: "new text")).to be(true)
      expect(old.reload.title).to eq("soldering basics")
    end
  end

  describe "#extract_valid_urls" do
    def valid_urls(description) = build(:learning_module, description: description).extract_valid_urls

    it "keeps each wiki address once" do
      expect(valid_urls("https://en.wiki.makerepo.com/a https://en.wiki.makerepo.com/a")).to eq(["https://en.wiki.makerepo.com/a"])
    end

    it "accepts the wiki host itself and its subdomains only" do
      expect(valid_urls("https://wiki.makerepo.com/a https://fr.wiki.makerepo.com/b https://evilwiki.makerepo.com/c " \
                        "https://wiki.makerepo.com.example.org/d https://example.org/wiki.makerepo.com"))
        .to eq(%w[https://wiki.makerepo.com/a https://fr.wiki.makerepo.com/b])
    end

    it "leaves out text that looks like an address but cannot be read as one" do
      expect(valid_urls("see a:078[ and https://en.wiki.makerepo.com/ok")).to eq(["https://en.wiki.makerepo.com/ok"])
    end

    it "leaves out an address without a host" do
      expect(valid_urls("mailto:someone@example.org")).to eq([])
    end
  end
end
