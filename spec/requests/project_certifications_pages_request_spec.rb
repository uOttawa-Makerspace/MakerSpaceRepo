# frozen_string_literal: true

require "rails_helper"

# A certification is earned in a training session or through a proficient project. The pages that list certifications
# show both kinds the same way: the training, the level and its medal.
RSpec.describe "Pages that show a certification earned through a project", :aggregate_failures, type: :request do
  let(:member) { create(:user, :regular_user, name: "Mia Member") }
  let(:laser) { create(:training, name_en: "Laser", description_en: "Cutting with light") }
  let(:sewing) { create(:training, name_en: "Sewing", description_en: "Needle and thread") }
  let(:page) { Nokogiri::HTML(response.body) }

  def certified_in_session(user = member)
    session = create(:training_session, training: laser, level: "Intermediate")
    Certification.create!(user: user, training_session: session, level: "Intermediate")
  end

  def certified_through_project(user = member)
    Certification.create!(user: user, level: "Advanced").tap do |certification|
      create(:proficient_project_session, certification: certification, level: "Advanced",
                                          proficient_project: create(:proficient_project, training: sewing))
    end
  end

  # The training, medal picture and level of each certification in the list under the skills.
  def medals
    page.css("img.skills-badges").filter_map do |image|
      text = image.parent.text.squish
      [text, image["src"][/(bronze|silver|golden|none)/]] if text.match?(/Laser|Sewing/)
    end
  end

  before do
    certified_in_session
    certified_through_project
  end

  it "lists both on the member's skills page, each with its level and medal",
     mutant_expression: "DevelopmentProgramsController#skills" do
    log_in!(member)

    get skills_development_programs_path

    expect(response).to have_http_status(:ok)
    expect(medals).to contain_exactly(["Laser Intermediate", "silver"], ["Sewing Advanced", "golden"])
  end

  it "lists both on the member's learning module page, each with its level and medal",
     mutant_expression: "LearningModuleTrackController#index" do
    log_in!(member)

    get learning_module_track_index_path

    expect(response).to have_http_status(:ok)
    expect(medals).to contain_exactly(["Laser Intermediate", "silver"], ["Sewing Advanced", "golden"])
  end

  it "shows the level of both beside a volunteer in the volunteer list, active or not",
     mutant_expression: "VolunteersController#volunteer_list" do
    [true, false].each do |active|
      volunteer = create(:user, :regular_user, name: active ? "Ava Active" : "Ian Inactive")
      Program.create!(user: volunteer, program_type: Program::VOLUNTEER, active: active)
      certified_in_session(volunteer)
      certified_through_project(volunteer)
    end
    log_in!(create(:user, :admin))

    get volunteer_list_volunteers_path

    ["Ava Active", "Ian Inactive"].each do |name|
      row = page.css("tr").find { |tr| tr.text.include?(name) }
      labels = row.css(".badge").map { |badge| badge.text.squish }
      expect(labels).to include("Laser Intermediate", "Sewing Advanced"), "#{name}: #{labels.inspect}"
    end
  end

  it "opens the admin page of each certification", mutant_expression: "Admin::CertificationsController#show" do
    log_in!(create(:user, :admin))

    shown = Certification.order(:id).map do |certification|
      get admin_certification_path(certification)
      [response.status, page_heading, response.body.include?(certification.training.description_en)]
    end

    expect(shown).to eq([[200, "Laser", true], [200, "Sewing", true]])
  end

  def page_heading = Nokogiri::HTML(response.body).at_css("h1")&.text
end
