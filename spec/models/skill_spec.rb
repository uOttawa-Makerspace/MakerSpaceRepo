require "rails_helper"

RSpec.describe Skill, type: :model do
  it "needs a name" do
    expect(build(:skill, name: "Welding")).to be_valid
    expect(build(:skill, name: nil)).not_to be_valid
    expect(build(:skill, name: " ")).not_to be_valid
  end

  it "lets a training of a skill stored without a name still be saved" do
    skill = build(:skill, name: nil)
    skill.save!(validate: false)
    training = create(:training, skill:)

    expect(training.update(name_en: "Laser cutting")).to be(true)
    expect(training.reload.name_en).to eq("Laser cutting")
  end

  it "sets its trainings' skill to none when it is deleted" do
    skill = create(:skill)
    training = create(:training, skill:)

    skill.destroy!

    expect(training.reload.skill_id).to be_nil
  end
end
