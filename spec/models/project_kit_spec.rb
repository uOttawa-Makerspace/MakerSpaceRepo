require "rails_helper"

RSpec.describe ProjectKit, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:proficient_project).without_validating_presence }
      it { should belong_to(:user).without_validating_presence }
    end
  end

  describe "Validations" do
    it "needs a project that exists" do
      kit = build(:project_kit, proficient_project: nil, proficient_project_id: 0)
      expect(kit).not_to be_valid
      expect(kit.errors[:proficient_project]).to be_present
    end

    it "keeps a kit whose account was deleted valid, but moves no kit to such an account" do
      gone = create(:user)
      gone.soft_delete!
      kit = create(:project_kit)
      kit.user.soft_delete!

      expect(ProjectKit.find(kit.id)).to be_valid
      expect(kit.reload.tap { |k| k.user_id = gone.id }).not_to be_valid
    end
  end
end
