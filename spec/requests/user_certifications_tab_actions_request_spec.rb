# frozen_string_literal: true

require "rails_helper"

# The certifications tab of a profile: the member sees their own certificates, staff and admins see anyone's.
# Demoting is an admin action, and the date links to the session's staff page for admins and for the staff
# trainer who ran it.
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

    expect(headings).to eq(["Training", "Trainer", "Created on", "Action"])
    expect(cells_per_row).to eq([4])
    expect(tab.css(".demote-button").map { |a| a["href"] })
      .to eq([open_modal_admin_certifications_path(id: certification.id)])
    expect(date_links).to eq([staff_training_session_path(training_session)])
  end

  it "leaves the capitals of the headings to the style" do
    content_login!(trainer)

    expect(tab.at_css("thead")["class"]).to include("text-uppercase")
  end

  it "offers the trainer the link to the session, with no demote button or action cell" do
    content_login!(trainer)

    expect(headings).to eq(["Training", "Trainer", "Created on"])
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

  it "lists to staff and admins each certificate with its badge, trainer and date" do
    [create(:user, :staff), create(:user, :admin)].each do |viewer|
      content_login!(viewer)
      cells = tab.css("tbody tr td")

      expect(cells[0].at_css("a")["href"]).to eq(badge_path(certification.badge_param))
      expect(cells[1].text.strip).to eq("Sam Trainer")
      expect(cells[2].text.strip).to eq(certification.created_at.strftime("%B %d, %Y"))
    end
  end

  it "gives a guest neither the certificates nor the trainer's name" do
    expect(tab).to be_nil
    expect(response.body).not_to include("Sam Trainer")
  end

  it "gives another member neither the certificates nor the trainer's name" do
    content_login!(create(:user, :regular_user))

    expect(tab).to be_nil
    expect(response.body).not_to include("Sam Trainer")
  end

  def tab_link
    Nokogiri::HTML(response.body).at_css("#certifications-tab")
  end

  it "shows a member their own certificates: badge, trainer and date, with no staff link or button" do
    content_login!(learner)

    expect(headings).to eq(["Training", "Trainer", "Created on"])
    expect(cells_per_row).to eq([3])
    cells = tab.css("tbody tr td")
    expect(cells[0].at_css("a")["href"]).to eq(badge_path(certification.badge_param))
    expect(cells[1].text.strip).to eq("Sam Trainer")
    expect(cells[2].text.strip).to eq(certification.created_at.strftime("%B %d, %Y"))
    expect(tab.css("a[href^='/staff/'], a[href^='/admin/'], .demote-button")).to be_empty
  end

  it "gives the member, staff and admins the tab" do
    [learner, create(:user, :staff), create(:user, :admin)].each do |viewer|
      content_login!(viewer)
      get user_path(learner.username)

      expect(tab_link).to be_present
    end
  end

  it "gives a guest and another member no tab" do
    get user_path(learner.username)
    expect(response).to have_http_status(:ok)
    expect(tab_link).to be_nil

    content_login!(create(:user, :regular_user))
    get user_path(learner.username)
    expect(response).to have_http_status(:ok)
    expect(tab_link).to be_nil
  end

  it "gives a volunteer who ran their own certificate's session no link to the staff page" do
    learner.update_columns(role: "volunteer")
    training_session.update_columns(user_id: learner.id)
    content_login!(learner)

    expect(cells_per_row).to eq([3])
    expect(date_links).to be_empty
  end

  it "tells a member with no certificate that there is none, without an empty table" do
    member = content_login!(create(:user, :regular_user))

    get user_path(member.username)

    pane = Nokogiri::HTML(response.body).at_css("#certifications-manager")
    expect(pane.text.strip).to eq("No certifications yet.")
    expect(pane.at_css("table")).to be_nil
  end

  it "writes the headings and the date in French" do
    learner.update!(locale: "fr")
    certification.update_columns(created_at: Time.zone.local(2026, 3, 5, 12))
    content_login!(learner)

    expect(headings).to eq(["Formation", "Formateur", "Créée le"])
    expect(tab.css("tbody tr td")[2].text.strip).to eq("5 mars 2026")
  end

  it "writes the admin's demotion buttons in French" do
    admin = create(:user, :admin, locale: "fr")
    content_login!(admin)

    expect(tab.at_css(".demote-button").text.strip).to eq("Rétrograder")
    expect(tab.at_css("a[href='#{demotions_admin_certifications_path}']").text.strip).to eq("Voir les rétrogradations")
  end
end
