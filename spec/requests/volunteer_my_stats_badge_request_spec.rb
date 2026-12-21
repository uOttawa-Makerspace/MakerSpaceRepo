# frozen_string_literal: true

require "rails_helper"

# The volunteer stats page shows, on each training the volunteer is certified in, the badge icon of
# their highest certification: the training's name and the level's numeral, coloured by skill.
# Production holds trainings on skills other than the two with their own colour, and trainings with
# no French name; both are shown on purpose.
RSpec.describe "Badge icon on the volunteer stats page",
  type: :request,
  mutant_expression: ["VolunteersController#my_stats", "User::TrainingProgress*"] do
  let(:user) { create(:user, :volunteer_with_volunteer_program) }
  let(:skill) { create(:skill) }
  # The page always lists trainings below the volunteer's top level, so the projects and learning
  # modules preloaded for the next level are read; a page with one Advanced training alone would not.
  let!(:uncertified_training) { create(:training, skill: skill, name_en: "Drill Press", name_fr: "Perceuse") }

  def certify(training, level)
    session = create(:training_session, training: training, level: level)
    create(:certification, user: user, training: training, training_session: session, level: level)
  end

  def badge_icon(training)
    Nokogiri::HTML(response.body).at_css("#training-card-#{training.id} svg[role=img]")
  end

  before { vol_login!(user) }

  { "Beginner" => "I", "Intermediate" => "II", "Advanced" => "III" }.each do |level, numeral|
    it "shows the badge icon of a #{level} certification with the training name and #{numeral}" do
      training = create(:training, skill: skill, name_en: "Laser Cutter", name_fr: "Découpeuse laser")
      certify(training, level)

      get my_stats_volunteers_path

      icon = badge_icon(training)
      expect(icon.at_css("title").text).to eq("Laser Cutter")
      expect(icon.css("tspan").map { |line| line.text.strip }).to eq(["Laser Cutter", numeral])
    end
  end

  it "shows no badge icon on a training the volunteer is not certified in" do
    training = create(:training, skill: skill, name_en: "Lathe", name_fr: "Tour")

    get my_stats_volunteers_path

    expect(Nokogiri::HTML(response.body).at_css("#training-card-#{training.id}")).to be_present
    expect(badge_icon(training)).to be_nil
  end

  it "shows the default colour for a training on a skill without its own colour" do
    other_skill = create(:skill, id: Skill.maximum(:id).to_i + 3)
    training = create(:training, skill: other_skill, name_en: "Soldering", name_fr: "Soudure")
    certify(training, "Beginner")

    get my_stats_volunteers_path

    expect(badge_icon(training).at_css("g")["fill"]).to eq("#3f7ed1")
  end

  it "shows the English name on the badge of a training with no French name, in French" do
    training = create(:training, skill: skill, name_en: "Embroidery", name_fr: "Broderie")
    training.update_column(:name_fr, "") # rubocop:disable Rails/SkipsModelValidations -- stored before the name was required
    certify(training, "Beginner")

    get my_stats_volunteers_path(locale: "fr")

    expect(badge_icon(training).at_css("title").text).to eq("Embroidery")
  end

  it "answers with a server error when the badge icon cannot be drawn, instead of hiding the icon" do
    training = create(:training, skill: skill, name_en: "Laser Cutter", name_fr: "Découpeuse laser")
    certify(training, "Beginner")
    allow(TrainingLevel).to receive(:numeral).and_raise(ArgumentError, "badge icon failed")

    get my_stats_volunteers_path

    expect(response).to have_http_status(:internal_server_error)
  end
end
