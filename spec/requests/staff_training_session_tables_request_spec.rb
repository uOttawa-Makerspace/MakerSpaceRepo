# frozen_string_literal: true

require "rails_helper"

# What the people tables of the two staff training session pages say about each person: who is listed, their
# certificates (training, trainer and date, earned in a session or through a proficient project), their exams
# in the session and whether they hold the session's training already.
RSpec.describe "Staff training session people tables",
               :aggregate_failures,
               type: :request,
               mutant_expression: "Staff::TrainingSessionsController*" do
  include ActiveSupport::Testing::TimeHelpers

  let(:space) { create(:space) }
  let(:training) { create(:training, name_en: "Laser", spaces: [space]) }
  let(:other_training) { create(:training, name_en: "Sewing") }
  let(:trainer) { create(:user, :staff, name: "Tina Trainer", space_id: space.id) }
  let(:other_trainer) { create(:user, :staff, name: "Omar Mentor") }
  let(:former_trainer) { create(:user, :staff, name: "Gil Former") }
  let(:record) { create(:training_session, user: trainer, training: training, space: space, level: "Beginner") }

  # Certificates in a session and through a project, one of them for the session's training and level.
  let(:holder) { person("Ada Holder", inside_until: 3.hours) }
  # In the session only, with one failed exam.
  let(:failer) { person("Ben Failer") }
  # In the session, without a certificate, a signed waiver or an exam of this session.
  let(:blank) { without_waiver(person("Cam Blank")) }
  # In the session with an expired exam that was never graded, and a certificate for another training at the session's
  # level, given by a trainer whose account was deleted since.
  let(:late) { person("Dee Late") }
  # Inside the space only.
  let(:visitor) { person("Eli Visitor", inside_until: 5.hours) }
  let(:newcomer) { without_waiver(person("Fay Newcomer", inside_until: 1.hour)) }

  before do
    travel_to(Time.zone.local(2026, 3, 10, 12))
    record.users << [holder, failer, blank, late]
    session_certificate(holder, other_training, other_trainer, "Intermediate", day: 3)
    project_certificate(holder, training, other_trainer, "Beginner", day: 4)
    # A demoted certificate is not listed and does not count as held.
    session_certificate(failer, training, trainer, "Beginner", day: 5).update_columns(active: false)
    session_certificate(late, other_training, former_trainer, "Beginner", day: 8)
    former_trainer.update_columns(deleted: true)
    # Created before the visitor, who leaves later: the order of the rows is not the order of the accounts.
    newcomer
    session_certificate(visitor, training, trainer, "Advanced", day: 6)
    project_certificate(visitor, other_training, trainer, "Beginner", day: 7)
    exams
    log_in!(trainer)
  end

  def without_waiver(user)
    user.tap { |u| u.update_columns(read_and_accepted_waiver_form: false) }
  end

  def person(name, inside_until: nil)
    create(:user, :regular_user, name: name).tap do |user|
      next unless inside_until

      create(:lab_session, user: user, space: space, sign_in_time: 2.days.ago, sign_out_time: inside_until.from_now)
    end
  end

  def session_certificate(user, trained, by, level, day:)
    session = create(:training_session, user: by, training: trained, space: space, level: level)
    dated(Certification.create!(user: user, training_session: session, level: level), day)
  end

  def project_certificate(user, trained, by, level, day:)
    certificate = Certification.create!(user: user, level: level)
    create(:proficient_project_session,
           certification: certificate, user: by, level: level,
           proficient_project: create(:proficient_project, training: trained, level: level))
    dated(certificate, day)
  end

  def dated(certificate, day)
    certificate.update_columns(updated_at: Time.zone.local(2026, 2, day, 12))
    certificate
  end

  # Written newest first: the page numbers them by when they were created.
  def exams
    exam(holder, "passed", created: 1.day)
    exam(holder, "failed", created: 2.days)
    exam(failer, "failed", created: 1.day)
    exam(late, "not started", created: 1.day, expired_at: 1.hour.ago)
    exam_of_another_session(blank)
  end

  def exam_of_another_session(user)
    other = create(:training_session, user: trainer, training: training, space: space)
    exam(user, "failed", created: 1.day, session: other)
  end

  def exam(user, status, created:, expired_at: 2.days.from_now, session: record)
    create(:exam, user: user, training_session: session, status: status, expired_at: expired_at,
                  created_at: created.ago)
  end

  def rows(table)
    Nokogiri::HTML(response.body).css("#{table} tr").reject { |row| row.css("td").empty? }
  end

  def name_of(row) = row.at_css("td.user-name").text.squish

  def email_of(row) = row.at_css("td.email-cell").text.squish

  # In no fixed order: the certificates of a person are read without one.
  def certificates(row) = row.css("td.certifications-cell .cert-holder").map { |cert| cert.text.squish }

  def certificate_text(trained, by, day) = "#{trained} #{trained} #{by} February 0#{day}, 2026"

  def expect_certificates(row, *expected)
    expect(certificates(row)).to match_array(expected)
  end

  def holder_certificates
    [certificate_text("Sewing", "Omar Mentor", 3), certificate_text("Laser", "Omar Mentor", 4)]
  end

  def visitor_certificates
    [certificate_text("Laser", "Tina Trainer", 6), certificate_text("Sewing", "Tina Trainer", 7)]
  end

  describe "the new session page" do
    before { get new_staff_training_session_path }

    it "lists the people inside, latest to leave first, each with their certificates" do
      listed = rows("#staff-users-table")

      expect(listed.map { |row| name_of(row) }).to eq(["Eli Visitor", "Ada Holder", "Fay Newcomer"])
      expect(listed.map { |row| email_of(row) }).to eq([visitor.email, holder.email, newcomer.email])
      expect(listed.map { |row| row["id"] }).to eq(["", "", "no-waiver"])
      ticked = listed.map { |row| row.at_css("input[type=checkbox]")["value"] }
      expect(ticked).to eq([visitor, holder, newcomer].map { |user| user.id.to_s })
      expect_certificates(listed[0], *visitor_certificates)
      expect_certificates(listed[1], *holder_certificates)
      expect_certificates(listed[2])
    end
  end

  describe "the session page", mutant_expression: "Staff::TrainingSessionsController#show" do
    before { get staff_training_session_path(record) }

    def trainee(name) = rows("#training-session-users-table").find { |row| name_of(row) == name }

    def exam_cell(name) = trainee(name).css("td")[4]

    def held_cell(name) = trainee(name).css("td")[5].text.squish

    def resend_actions(name) = exam_cell(name).css("form").map { |form| form["action"] }

    def resend_path(user) = create_for_single_user_exams_path(training_session_id: record.id, user_id: user.id)

    it "lists the people in the session, each with their certificates" do
      listed = rows("#training-session-users-table")

      expect(listed.map { |row| name_of(row) }).to contain_exactly("Ada Holder", "Ben Failer", "Cam Blank", "Dee Late")
      expect(email_of(trainee("Ada Holder"))).to eq(holder.email)
      expect(trainee("Cam Blank")["id"]).to eq("no-waiver")
      expect_certificates(trainee("Ada Holder"), *holder_certificates)
      expect_certificates(trainee("Dee Late"), certificate_text("Sewing", "Gil Former", 8))
      ["Ben Failer", "Cam Blank"].each { |name| expect_certificates(trainee(name)) }
    end

    it "shows each person's exams of this session, oldest first" do
      expect(exam_cell("Ada Holder").text.squish).to eq("E1: Failed E2: Passed")
      expect(exam_cell("Ben Failer").text.squish).to eq("E1: Failed Resend Exam")
      expect(exam_cell("Cam Blank").text.squish).to eq("NA")
      expect(exam_cell("Dee Late").text.squish).to eq("E1: Not started Resend Exam")
    end

    it "offers the resend button to a single failed or expired exam, addressed to that person" do
      expect(resend_actions("Ben Failer")).to eq([resend_path(failer)])
      expect(resend_actions("Dee Late")).to eq([resend_path(late)])
      expect(resend_actions("Ada Holder")).to be_empty
      expect(resend_actions("Cam Blank")).to be_empty
    end

    it "says who holds the session's training at its level already" do
      expect(held_cell("Ada Holder")).to eq(training.name)
      expect(["Ben Failer", "Cam Blank", "Dee Late"].map { |name| held_cell(name) }).to all(eq("None"))
    end

    it "lists the people inside who are not in the session, latest to leave first, with their certificates" do
      listed = rows("#space-users-table")

      expect(listed.map { |row| name_of(row) }).to eq(["Eli Visitor", "Fay Newcomer"])
      expect(listed.map { |row| email_of(row) }).to eq([visitor.email, newcomer.email])
      expect_certificates(listed[0], *visitor_certificates)
      expect_certificates(listed[1])
    end
  end
end

# With Bullet on (CI) these also fail when the pages load ahead something no row reads.
RSpec.describe "Staff training session pages with little to load",
               :aggregate_failures,
               type: :request,
               mutant_expression: ["Staff::TrainingSessionsController*", "Staff::TrainingSessionsController#show"] do
  let(:space) { create(:space) }
  let(:trainer) { create(:user, :staff, name: "Tina Trainer", space_id: space.id) }
  let(:record) { create(:training_session, user: trainer, space: space) }

  def person
    create(:user, :regular_user).tap do |user|
      create(:lab_session, user: user, space: space, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.from_now)
    end
  end

  def certificate_counts
    Nokogiri::HTML(response.body).css("td.certifications-cell").map { |cell| cell.css(".cert-holder").size }
  end

  def open_both_pages
    log_in!(trainer)
    [new_staff_training_session_path, staff_training_session_path(record)].map do |path|
      get path
      expect(response).to have_http_status(:ok)
      certificate_counts
    end
  end

  it "lists people who have no certificate" do
    record.users << [person, person]
    person
    person

    expect(open_both_pages).to eq([[0, 0, 0, 0], [0, 0, 0, 0]])
  end

  it "lists people whose certificates were all earned through projects" do
    people = [person, person]
    record.users << people.first
    people.each do |user|
      create(:proficient_project_session, certification: Certification.create!(user: user, level: "Beginner"))
    end

    expect(open_both_pages).to eq([[1, 1], [1, 1]])
  end

  it "lists people whose certificates were all earned in sessions" do
    people = [person, person]
    record.users << people.first
    people.each { |user| create(:certification, user: user) }

    expect(open_both_pages).to eq([[1, 1], [1, 1]])
  end

  it "opens with nobody inside and nobody in the session" do
    expect(open_both_pages).to eq([[], []])
  end
end
