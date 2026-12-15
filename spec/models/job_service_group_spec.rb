require "rails_helper"

RSpec.describe JobServiceGroup, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:job_type).without_validating_presence }
    end

    context "has_many" do
      it { should have_many(:job_services) }
    end
  end

  describe "Validations" do
    context "name" do
      subject { build :job_service_group }
      it { should validate_presence_of(:name) }
      it { should validate_uniqueness_of(:name) }
    end

    context "job_type" do
      subject { build :job_service_group }
      it { should validate_presence_of(:job_type) }

      it "is valid with a job type that is not saved yet" do
        expect(build(:job_service_group)).to be_valid
      end
    end
  end

  describe "messages for a missing job type" do
    {
      en: ["Job type This field is required."],
      fr: ["Type de commande Ce champ est requis."]
    }.each do |locale, messages|
      it "names the job type in #{locale}" do
        record = JobServiceGroup.new(name: "Group")
        I18n.with_locale(locale) { record.validate }
        I18n.with_locale(locale) { expect(record.errors.full_messages).to eq(messages) }
      end
    end
  end
end
