# frozen_string_literal: true

require "rails_helper"

RSpec.describe SearchableByText do
  let!(:jose) { create(:user, name: "José Fernández", username: "jfern", email: "jose.f@example.test") }
  let!(:other) { create(:user, name: "Alex Plain", username: "aplain", email: "alex.p@example.test") }

  it "matches any of the given columns, ignoring case and accents" do
    expect(User.matching_text("JOSE", :name, :username)).to contain_exactly(jose)
    expect(User.matching_text("fernandez", :name)).to contain_exactly(jose)
    expect(User.matching_text("APLAIN", :name, :username)).to contain_exactly(other)
    expect(User.matching_text("aplain", :name)).to be_empty
  end

  it "ignores accents in the term too" do
    expect(User.matching_text("José", :name)).to contain_exactly(jose)
    expect(User.matching_text("fernández", :name)).to contain_exactly(jose)
  end

  it "strips the term" do
    expect(User.matching_text("  alex  ", :name)).to contain_exactly(other)
  end

  it "returns every row for a blank term" do
    [nil, "", "   "].each do |blank|
      expect(User.matching_text(blank, :name)).to include(jose, other)
    end
  end

  it "matches % and _ literally" do
    percent = create(:user, name: "100% Sure", username: "pct")
    underscore = create(:user, name: "Snake_Case", username: "snk")
    expect(User.matching_text("%", :name)).to contain_exactly(percent)
    expect(User.matching_text("_", :name)).to contain_exactly(underscore)
    expect(User.matching_text("a_e", :name)).to be_empty
  end

  it "does not treat a quote in the term as SQL" do
    expect(User.matching_text("'; --", :name)).to be_empty
  end

  it "searches columns of joined tables and composes with other conditions" do
    training = create(:training, name_en: "Lathe Basics")
    session = create(:training_session, training: training)
    cert = create(:certification, user: jose, training_session: session, training: training)
    create(:certification, user: other)
    scope = Certification.joins(:user, :training)
    expect(scope.matching_text("LATHE", "users.name", "trainings.name_en")).to contain_exactly(cert)
    expect(scope.matching_text("josé", "users.name", "trainings.name_en")).to contain_exactly(cert)
    expect(scope.where(level: "Nonexistent").matching_text("lathe", "trainings.name_en")).to be_empty
  end
end
