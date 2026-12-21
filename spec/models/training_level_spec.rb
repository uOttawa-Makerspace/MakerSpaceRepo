# frozen_string_literal: true

require "rails_helper"

RSpec.describe TrainingLevel do
  it "lists the levels lowest first, and General before them where it is allowed" do
    expect(described_class::ALL).to eq(%w[Beginner Intermediate Advanced])
    expect(described_class::WITH_GENERAL).to eq(%w[General Beginner Intermediate Advanced])
    expect(described_class.enum_values).to eq(beginner: "Beginner", intermediate: "Intermediate", advanced: "Advanced")
  end

  it "ranks the levels and gives nothing a rank that is not a level" do
    expect(%w[Beginner Intermediate Advanced].map { |level| described_class.rank(level) }).to eq([0, 1, 2])
    expect(["General", nil, "beginner"].map { |level| described_class.rank(level) }).to eq([nil, nil, nil])
  end

  it "picks the highest level among several" do
    expect(described_class.highest(%w[Intermediate Beginner])).to eq("Intermediate")
    expect(described_class.highest(%w[Advanced Beginner])).to eq("Advanced")
    expect(described_class.highest(["General", nil])).to be_nil
  end

  it "lists the levels up to one, Beginner alone for anything else" do
    expect(described_class.up_to("Intermediate")).to eq(%w[Beginner Intermediate])
    expect(described_class.up_to("Advanced")).to eq(%w[Beginner Intermediate Advanced])
    expect(described_class.up_to(nil)).to eq(%w[Beginner])
  end

  it "names the level to work towards next" do
    expect([nil, "Beginner", "Intermediate", "Advanced", "Expert"].map { |level| described_class.after(level) })
      .to eq(["Beginner", "Intermediate", "Advanced", nil, "Beginner"])
  end

  it "names a level in the current language and keeps anything else as stored" do
    expect(described_class.label("Advanced")).to eq("Advanced")
    I18n.with_locale(:fr) do
      expect(%w[Beginner Intermediate Advanced Expert].map { |level| described_class.label(level) })
        .to eq(%w[Débutant Intermédiaire Avancé Expert])
    end
    expect([nil, ""].map { |level| described_class.label(level) }).to eq(["", ""])
  end

  it "gives each level its medal and badge numeral, with a fallback for anything else" do
    expect(%w[Beginner Intermediate Advanced].map { |level| described_class.medal(level) })
      .to eq(%w[bronze silver golden])
    expect(described_class.medal(nil)).to eq("none")
    expect(%w[Beginner Intermediate Advanced General].map { |level| described_class.numeral(level) })
      .to eq(%w[I II III III])
  end

  it "gives each level the icon and colour of its status label, and nothing for anything else" do
    expect(described_class.status_look("Intermediate")).to eq(icon: "🦩", color: "#969600")
    expect(described_class.status_look("General")).to be_nil
  end
end
