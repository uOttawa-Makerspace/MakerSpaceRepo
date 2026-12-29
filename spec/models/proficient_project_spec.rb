require "rails_helper"

RSpec.describe ProficientProject, type: :model do
  it "refuses a negative CC price, accepts 0" do
    expect(build(:proficient_project, cc: -1)).not_to be_valid
    expect(build(:proficient_project, cc: 0)).to be_valid
  end

  it "refuses a fractional CC price (the integer column would truncate 2.9 to 2)" do
    ["2.9", 2.9].each do |price|
      project = build(:proficient_project, cc: price)
      expect(project).not_to be_valid
      expect(project.errors[:cc]).to eq(["must be an integer"])
    end
    expect(build(:proficient_project, cc: "3")).to be_valid
  end

  it "the database refuses a negative CC price too (CHECK proficient_projects_cc_non_negative)" do
    project = create(:proficient_project, cc: 10)
    expect { project.update_column(:cc, -1) }.to raise_error(ActiveRecord::CheckViolation, /proficient_projects_cc_non_negative/)
  end

  describe "Association" do
    context "has_many" do
      it { should have_many(:photos) }
      it { should have_many(:repo_files) }
      it { should have_many(:videos) }
      it { should have_many(:project_requirements) }
      it { should have_many(:required_projects) }
      it { should have_many(:inverse_project_requirements) }
      it { should have_many(:inverse_required_projects) }
      it { should have_many(:cc_moneys) }
      it { should have_many(:order_items) }
      it { should have_many(:project_kits) }
      it { should have_many(:proficient_project_sessions).dependent(:restrict_with_error) }
      it "refuses to be deleted while sessions hold certifications, keeping everything" do
        record = create(:proficient_project_session)
        project = record.proficient_project
        cert = record.certification

        expect { project.destroy }.not_to change { [ProficientProject.count, ProficientProjectSession.count, Certification.unscoped.count] }
        expect(project.errors.full_messages.to_sentence).to include("This project has sessions and cannot be deleted.")
        expect(Certification.unscoped.exists?(cert.id)).to be(true)
      end
      it "dependent destroy: should destroy project kits if destroyed" do
        proficient_project = create(:proficient_project_with_project_kits)
        expect { proficient_project.destroy }.to change { ProjectKit.count }.by(
          -proficient_project.project_kits.count
        )
      end
    end

    context "belongs_to" do
      it { should belong_to(:training).without_validating_presence }
      it { should belong_to(:drop_off_location).without_validating_presence }
    end

    context "has_and_belongs_to_many" do
    end
  end

  describe "Validations" do
    context "title" do
      subject { build :proficient_project }
      it do
        should validate_presence_of(:title).with_message("A title is required.")
      end
      it do
        should validate_uniqueness_of(:title).case_insensitive.with_message(
                 "Title already exists"
               )
      end
    end
  end

  describe "Model methods" do
    context "title case" do
      it "is normalised before the uniqueness check" do
        create(:proficient_project, title: "Cool widget")
        pp = build(:proficient_project, title: "cool widget")
        expect(pp).not_to be_valid
        expect(pp.errors[:title]).to be_present
      end

      it "keeps an existing project editable for other fields" do
        pp = create(:proficient_project, title: "Dup")
        other = create(:proficient_project, title: "Other")
        other.update_columns(title: "DUP")
        expect(other.reload.update(description: "changed")).to be(true)
        expect(other.reload.title).to eq("DUP")
        expect(pp.reload.title).to eq("Dup")
      end
    end

    context "clearing the title" do
      it "is invalid with a presence error and leaves the title nil" do
        pp = create(:proficient_project, title: "Keep me")
        pp.title = nil
        expect { pp.valid? }.not_to raise_error
        expect(pp.title).to be_nil
        expect(pp.errors[:title]).to be_present
      end
    end

    context "#capitalize_title" do
      it "should capitalize the title" do
        pp = build(:proficient_project, title: "abc")
        pp.capitalize_title
        expect(pp.title).to eq("Abc")
      end
    end

    context "localized title and description" do
      it "reads the title and description in the requested language, English when the French is blank" do
        pp = create(:proficient_project, title: "Coaster", title_fr: "Sous-verre", description: "<p>Cut</p>",
                                         description_fr: "")

        expect([pp.localized_title(:fr), pp.localized_title(:en)]).to eq(%w[Sous-verre Coaster])
        expect(pp.localized_description(:fr)).to eq("<p>Cut</p>")
      end
    end

    describe "#remove_ticked_videos",
             mutant_expression: ["ProficientProject", "ProficientProject#remove_ticked_videos"] do
      let(:project) { create(:proficient_project) }
      let!(:first_video) { create(:video, :with_video, proficient_project: project) }
      let!(:second_video) { create(:video, :with_video, proficient_project: project) }
      let(:ticked) { [first_video, second_video].map { |video| video.video.first.id }.join(",") }

      it "removes the ticked files and the videos left without a file" do
        project.remove_ticked_videos(ticked)
        expect(Video.where(id: [first_video.id, second_video.id])).to be_empty
      end

      it "removes none of them when the surrounding write is rolled back" do
        ProficientProject.transaction(requires_new: true) do
          project.remove_ticked_videos(ticked)
          raise ActiveRecord::Rollback
        end
        expect(Video.where(id: [first_video.id, second_video.id]).count).to eq(2)
        expect(first_video.reload.video).to be_attached
      end
    end

    describe "#delete_all_badge_requirements" do
      it "should delete all badge requirements" do
        pp = create(:proficient_project, :with_training_requirements)
        expect(
          TrainingRequirement.where(proficient_project_id: pp.id).count
        ).to eq(2)
        ProficientProject.find(pp.id).training_requirements.destroy_all
        expect(
          TrainingRequirement.where(proficient_project_id: pp.id).count
        ).to eq(0)
      end
    end

    describe "#create_training_requirements",
             mutant_expression: ["ProficientProject", "ProficientProject#create_training_requirements"] do
      it "should create training requirements" do
        pp = create(:proficient_project)
        training_1 = create(:training)
        training_2 = create(:training)
        ProficientProject.find(pp.id).create_training_requirements(
          training_1.id, "Beginner"
        )
        ProficientProject.find(pp.id).create_training_requirements(
          training_2.id, "Beginner"
        )
        expect(
          TrainingRequirement.where(proficient_project_id: pp.id).count
        ).to eq(2)
      end
    end

    describe "URLS in description" do
      let(:pp_with_link) do
        create(
          :proficient_project,
          description:
            "Description, description... https://en.wiki.makerepo.com/wiki/Virtual_Reality https://makerepo.com/ https://en.wiki.makerepo.com/wiki/Raspberry_Pi"
        )
      end
      
      let(:pp_without_link) do
        create(:proficient_project, description: "no link")
      end

      context "#extract_urls" do
        it "should return all urls" do
          expect(pp_with_link.extract_urls).to eq(
            %w[
              https://en.wiki.makerepo.com/wiki/Virtual_Reality
              https://makerepo.com/
              https://en.wiki.makerepo.com/wiki/Raspberry_Pi
            ]
          )
        end

        it "should return []" do
          expect(pp_without_link.extract_urls).to eq([])
        end
      end

      context "#extract_valid_urls" do
        it "should return urls from wiki.makerepo" do
          expect(pp_with_link.extract_valid_urls).to eq(
            %w[
              https://en.wiki.makerepo.com/wiki/Virtual_Reality
              https://en.wiki.makerepo.com/wiki/Raspberry_Pi
            ]
          )
        end

        it "should return nil" do
          expect(pp_without_link.extract_valid_urls).to eq([])
        end
      end
    end
  end

  describe "level values" do
    # The values the database check on proficient_projects.level allows.
    it "accepts every value the database allows, and none" do
      ["General", "Beginner", "Intermediate", "Advanced", nil].each do |value|
        record = build(:proficient_project, level: value)
        record.valid?
        expect(record.errors[:level]).to be_empty, "expected #{value.inspect} to be accepted"
      end
    end

    it "refuses any other value with a message in English and French" do
      record = build(:proficient_project, level: "Expert")
      expect(record).not_to be_valid
      expect(record.errors.full_messages_for(:level)).to eq(["Level must be one of the levels the form offers"])
      I18n.with_locale(:fr) do
        record.valid?
        expect(record.errors.full_messages_for(:level)).to eq(["Niveau doit être l'un des niveaux proposés par le formulaire"])
      end
    end
  end
end

RSpec.describe ProficientProject, "#training_requirement_pairs", type: :model do
  it "pairs each training id with the level sent beside it" do
    expect(build(:proficient_project).training_requirement_pairs(%w[3 4], %w[Beginner Advanced]))
      .to eq([%w[3 Beginner], %w[4 Advanced]])
  end

  it "refuses trainings sent without their levels with a message in English and French" do
    project = build(:proficient_project)
    expect { project.training_requirement_pairs(%w[3], nil) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(project.errors[:base]).to eq(["Each required training needs a level."])
    I18n.with_locale(:fr) do
      expect(project.errors.full_messages).to eq(["Chaque formation requise doit avoir un niveau."])
    end
  end
end

RSpec.describe ProficientProject, type: :model do
  describe "#create_training_requirements" do
    let(:project) { create(:proficient_project) }
    let(:training) { create(:training) }

    it "links the training at the level given" do
      project.create_training_requirements(training.id, "Advanced")

      expect(project.training_requirements.reload.pluck(:training_id, :level)).to eq([[training.id, "Advanced"]])
    end
  end

  describe "#training_requirement_pairs" do
    it "has no pairs when nothing was sent" do
      expect(build(:proficient_project).training_requirement_pairs(nil, nil)).to eq([])
      expect(build(:proficient_project).training_requirement_pairs("3", "Beginner")).to eq([%w[3 Beginner]])
    end

    it "raises with the project that carries the message" do
      project = build(:proficient_project)
      expect { project.training_requirement_pairs(%w[3], []) }
        .to raise_error(ActiveRecord::RecordInvalid) { |error| expect(error.record).to equal(project) }
    end
  end

  describe "#replace_training_requirements" do
    let(:project) { create(:proficient_project) }
    let(:trainings) { create_list(:training, 3) }
    let!(:kept) { project.create_training_requirements(trainings[0].id, "Beginner") }
    let!(:dropped) { project.create_training_requirements(trainings[1].id, "Advanced") }

    def rows = TrainingRequirement.where(proficient_project_id: project.id).order(:id).pluck(:training_id, :level)

    def replace(ids, levels) = ProficientProject.find(project.id).replace_training_requirements(ids.map(&:to_s), levels)

    it "keeps the matching rows, removes the others and adds each missing one once" do
      replace([trainings[0].id, trainings[2].id, trainings[2].id], %w[Beginner Intermediate Intermediate])

      expect(rows).to eq([[trainings[0].id, "Beginner"], [trainings[2].id, "Intermediate"]])
      expect(TrainingRequirement.exists?(kept.id)).to be(true)
      expect(TrainingRequirement.exists?(dropped.id)).to be(false)
    end

    it "replaces the row when the level of a training changes" do
      replace([trainings[0].id, trainings[1].id], %w[Intermediate Advanced])

      expect(rows).to eq([[trainings[1].id, "Advanced"], [trainings[0].id, "Intermediate"]])
    end

    it "does not add a row another request added since the rows were read" do
      stale = ProficientProject.find(project.id)
      stale.training_requirements.load
      project.create_training_requirements(trainings[2].id, "Beginner")

      stale.replace_training_requirements([trainings[2].id.to_s], ["Beginner"])

      expect(rows).to eq([[trainings[2].id, "Beginner"]])
    end

    it "changes nothing when one level is not offered" do
      before = rows

      expect { replace([trainings[2].id], ["Expert"]) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(rows).to eq(before)
    end

    it "changes nothing when the levels are missing" do
      expect { replace([trainings[2].id], []) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(rows.size).to eq(2)
    end
  end

  describe "#remove_ticked_videos" do
    let(:project) { create(:proficient_project) }

    def video_with_files(count, owner = project)
      create(:video, proficient_project: owner, video: Array.new(count) { FilesTestHelper.mp4 })
    end

    def file_ids(video) = video.video.attachments.map(&:id)

    it "removes the ticked files only, and a video left with none" do
      emptied = video_with_files(1)
      halved = video_with_files(2)
      untouched = video_with_files(1)
      bare = create(:video, proficient_project: project)
      elsewhere = video_with_files(1, create(:proficient_project))
      keep = file_ids(halved).last
      ticked = [file_ids(emptied).first, file_ids(halved).first, file_ids(elsewhere).first].join(",")

      ProficientProject.find(project.id).remove_ticked_videos(ticked)

      expect(Video.where(id: [emptied, halved, untouched, bare, elsewhere].map(&:id)).order(:id))
        .to eq([halved, untouched, bare, elsewhere])
      expect(Video.find(halved.id).video.attachments.map(&:id)).to eq([keep])
      expect(Video.find(untouched.id).video.attachments.size).to eq(1)
      expect(Video.find(elsewhere.id).video.attachments.size).to eq(1)
    end

    it "removes nothing when one of the videos cannot be removed" do
      videos = [video_with_files(1), video_with_files(1)]
      ticked = videos.flat_map { |video| file_ids(video) }.join(",")
      calls = 0
      allow_any_instance_of(Video).to receive(:destroy).and_wrap_original do |original|
        raise ActiveRecord::ActiveRecordError, "database down" if (calls += 1) == 2

        original.call
      end

      expect { ProficientProject.find(project.id).remove_ticked_videos(ticked) }.to raise_error(ActiveRecord::ActiveRecordError)

      expect(videos.map { |video| Video.find(video.id).video.attachments.size }).to eq([1, 1])
    end

    it "removes nothing when nothing is ticked" do
      video = video_with_files(1)

      expect(ProficientProject.find(project.id).remove_ticked_videos("")).to be_nil

      expect(Video.find(video.id).video.attachments.size).to eq(1)
    end
  end
end
