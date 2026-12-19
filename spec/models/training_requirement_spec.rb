require "rails_helper"

RSpec.describe TrainingRequirement, type: :model do
  describe "Associations" do
    context "belongs_to" do
      it { should belong_to(:proficient_project).without_validating_presence }
      it { should belong_to(:training).without_validating_presence }
    end
  end

  describe "level values" do
    # The values the database check on training_requirements.level allows.
    it "accepts every value the database allows, and none" do
      ["General", "Beginner", "Intermediate", "Advanced", nil].each do |value|
        record = build(:training_requirement, level: value)
        record.valid?
        expect(record.errors[:level]).to be_empty, "expected #{value.inspect} to be accepted"
      end
    end

    it "refuses any other value with a message in English and French" do
      record = build(:training_requirement, level: "Expert")
      expect(record).not_to be_valid
      expect(record.errors.full_messages_for(:level)).to eq(["Level must be one of the levels the form offers"])
      I18n.with_locale(:fr) do
        record.valid?
        expect(record.errors.full_messages_for(:level)).to eq(["Niveau doit être l'un des niveaux proposés par le formulaire"])
      end
    end
  end
end
