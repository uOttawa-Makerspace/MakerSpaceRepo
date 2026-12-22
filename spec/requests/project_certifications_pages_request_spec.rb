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
      create(:proficient_project_session, certification: certification, level: "Advanced", user: create(:user, :staff),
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

  # The staff member who approved the project is its trainer, also after their account was deleted.
  describe "when the approver's account was deleted" do
    let(:space) { create(:space) }
    let(:approval) { ProficientProjectSession.sole }

    before { approval.user.tap { |user| user.update!(name: "Gil Former") }.soft_delete! }

    it "still names them on the member's profile", mutant_expression: "UsersController#show" do
      log_in!(create(:user, :admin))

      get user_path(member.username)

      expect(response).to have_http_status(:ok)
      trainers = page.css("#certifications-manager tbody tr td:nth-child(2)").map { |cell| cell.text.squish }
      expect(trainers).to include("Gil Former")
    end

    it "still names them on the page of a training session the member is in",
       mutant_expression: "Staff::TrainingSessionsController#show" do
      admin = create(:user, :admin)
      session = create(:training_session, space: space, user: admin)
      session.users << member
      log_in!(admin)

      get staff_training_session_path(session)

      expect(response).to have_http_status(:ok)
      expect(page.css(".training-session-users-table .cert-holder").map { |cert| cert.text.squish })
        .to include(a_string_starting_with("Sewing Sewing Gil Former"))
    end
  end

  describe "the staff page of a project's approval",
           mutant_expression: "Staff::ProficientProjectSessionsController#show" do
    let(:approval) { ProficientProjectSession.sole }
    let(:names) { page.css("td.user-name").map { |cell| [cell.text.squish, cell.at_css("a")&.[]("href")] } }
    let(:badge) { page.at_css(".training-session-users-table td:last-child").text.squish }

    before do
      approval.user.update!(name: "Gil Former")
      log_in!(create(:user, :staff))
    end

    it "names the badge awarded" do
      get staff_proficient_project_session_path(approval)

      expect(badge).to eq("Sewing")
    end

    it "opens without a badge name when the project names no training, or is missing" do
      changes = [-> { approval.proficient_project.update_columns(training_id: nil) },
                 -> { approval.update_columns(proficient_project_id: nil) }]
      shown = changes.map do |change|
        change.call
        get staff_proficient_project_session_path(approval)
        [response.status, badge]
      end

      expect(shown).to eq([[200, ""], [200, ""]])
    end

    it "opens after the certification was demoted, and says so" do
      approval.certification.deactivate(create(:user, :admin))

      get staff_proficient_project_session_path(approval)

      expect(response).to have_http_status(:ok)
      expect(names).to eq([["Mia Member", user_path(member.username)],
                           ["Gil Former", user_path(approval.user.username)]])
      expect(page.text).to include("Completed")
      expect(badge).to eq("Sewing (demoted)")
    end

    it "marks an approver whose account was deleted, without a link" do
      approval.user.soft_delete!

      get staff_proficient_project_session_path(approval)

      expect(response).to have_http_status(:ok)
      expect(names.last).to eq(["Gil Former (deleted account)", nil])
    end
  end

  def page_heading = Nokogiri::HTML(response.body).at_css("h1")&.text
end
