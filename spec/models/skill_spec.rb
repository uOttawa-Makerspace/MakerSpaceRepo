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

  it "cannot be deleted while trainings use it, and keeps them unchanged" do
    skill = create(:skill)
    stamp = Time.zone.local(2026, 1, 5, 9, 0, 0)
    training = create(:training, skill:, updated_at: stamp)

    expect(skill.destroy).to be(false)

    expect(Skill.where(id: skill.id)).to exist
    expect(training.reload).to have_attributes(skill_id: skill.id, updated_at: stamp)
    expect(skill.errors.full_messages)
      .to eq(["This skill type can't be deleted while trainings use it. Move them to another skill type first."])
  end

  it "can be deleted once no training uses it" do
    skill = create(:skill)
    other_training = create(:training, skill: create(:skill))

    expect(skill.destroy).to be_truthy

    expect(Skill.where(id: skill.id)).not_to exist
    expect(other_training.reload.skill_id).not_to be_nil
  end
end
