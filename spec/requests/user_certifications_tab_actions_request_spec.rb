# frozen_string_literal: true

require "rails_helper"

# What the certifications tab of a profile offers: demoting is an admin action, and the date links to the
# session's staff page for admins and for the trainer who ran it.
RSpec.describe "Profile certifications tab actions", type: :request do
  include ContentSpecHelpers

  let(:learner) { create(:user, :regular_user) }
  let(:trainer) { create(:user, :staff, name: "Sam Trainer") }
  let(:training_session) { create(:training_session, user: trainer, level: "Beginner") }
  let!(:certification) { Certification.create!(user: learner, training_session: training_session, level: "Beginner") }

  def tab
    get user_path(learner.username)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).at_css("#certifications-manager")
  end

  def headings = tab.css("th").map { |cell| cell.text.strip }

  def cells_per_row = tab.css("tbody tr").map { |row| row.css("td").size }

  def date_links = tab.css("tbody td a[href^='/staff/']").map { |link| link["href"] }

  it "offers an admin the demote button under its heading, and the link to the session" do
    content_login!(create(:user, :admin))

    expect(headings).to eq(["TRAINING", "TRAINER", "CREATED ON", "ACTION"])
    expect(cells_per_row).to eq([4])
    expect(tab.css(".demote-button").map { |a| a["href"] })
      .to eq([open_modal_admin_certifications_path(id: certification.id)])
    expect(date_links).to eq([staff_training_session_path(training_session)])
  end

  it "offers the trainer the link to the session, with no demote button or action cell" do
    content_login!(trainer)

    expect(headings).to eq(["TRAINING", "TRAINER", "CREATED ON"])
    expect(cells_per_row).to eq([3])
    expect(tab.css(".demote-button")).to be_empty
    expect(date_links).to eq([staff_training_session_path(training_session)])
  end

  it "offers a staff member with the trainer's name neither the link nor the button" do
    content_login!(create(:user, :staff, name: trainer.name))

    expect(cells_per_row).to eq([3])
    expect(tab.css(".demote-button")).to be_empty
    expect(date_links).to be_empty
    expect(tab.css("tbody td").last.text.strip).to eq(certification.created_at.strftime("%B %d, %Y"))
  end

  it "links the trainer of a proficient project certification to its session" do
    project_certification = Certification.create!(user: create(:user, :regular_user), level: "Beginner")
    project_session = create(:proficient_project_session, certification: project_certification,
      proficient_project: create(:proficient_project, training: create(:training)), user: trainer, level: "Beginner")
    content_login!(trainer)

    get user_path(project_certification.user.username)

    expect(response).to have_http_status(:ok)
    links = Nokogiri::HTML(response.body).css("#certifications-manager tbody td a[href^='/staff/']")
    expect(links.map { |link| link["href"] }).to eq([staff_proficient_project_session_path(id: project_session.id)])
  end

  it "shows a regular user no certification management tab" do
    content_login!(learner)

    expect(tab).to be_nil
  end
end
