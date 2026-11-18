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

  describe "Scopes" do
    context "#filter_by_level" do
      it "should only get private repos" do
        # Create exactly what we need for THIS test
        beginner_count = 2
        create_list(:proficient_project, beginner_count)
        create_list(:proficient_project, 2, :intermediate)
        create(:proficient_project, :advanced)
        
        total_count = ProficientProject.count
        intermediate_and_advanced_count = 3
        
        expect(ProficientProject.filter_by_level("Beginner").count).to eq(
          total_count - intermediate_and_advanced_count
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

    context "#filter_by_attribute" do
      # Add cleanup to ensure clean slate
      before(:each) do
        ProficientProject.destroy_all
        
        create_list(:proficient_project, 3) # 3 Beginners (default)
        create(:proficient_project, :intermediate)
        create_list(:proficient_project, 2, :advanced)
      end

      it "should get the right level" do
        expect(
          ProficientProject.filter_by_attribute("level", "Beginner").count
        ).to eq(3)
      end

      it "should get the right category" do
        expect(
          ProficientProject.filter_by_attribute(
            "category",
            Training.last.name
          ).count
        ).to eq(1)
      end

      it "should get the right search result" do
        expect(
          ProficientProject.filter_by_attribute("search", "Intermediate").count
        ).to eq(1)
      end

      it "matches the French title and description in a search too" do
        by_title = create(:proficient_project, title: "Coaster", title_fr: "Sous-verre")
        by_description = create(:proficient_project, title: "Tag", description_fr: "<p>Gravure fine</p>")

        expect(ProficientProject.filter_by_attribute("search", "sous-verre")).to eq([by_title])
        expect(ProficientProject.filter_by_attribute("search", "gravure")).to eq([by_description])
      end

      it "reads the title and description in the requested language, English when the French is blank" do
        pp = create(:proficient_project, title: "Coaster", title_fr: "Sous-verre", description: "<p>Cut</p>",
                                         description_fr: "")

        expect([pp.localized_title(:fr), pp.localized_title(:en)]).to eq(%w[Sous-verre Coaster])
        expect(pp.localized_description(:fr)).to eq("<p>Cut</p>")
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

    describe "#create_training_requirements" do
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
