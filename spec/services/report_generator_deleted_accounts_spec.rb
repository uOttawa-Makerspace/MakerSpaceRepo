# frozen_string_literal: true

require "rails_helper"

# Every report names and counts a person whose account was deleted afterwards. The name carries the mark of the
# staff pages, in English like the workbook headers; every other cell stays as stored, except a deleted account's
# email in the training session and present users workbooks, which is left empty. The kit report's buyers
# are covered in report_generator_workbooks_spec.rb.
RSpec.describe ReportGenerator do
  include Chunk18Helpers

  let(:march10) { Time.utc(2026, 3, 10, 15, 0, 0) }
  let(:from) { Time.zone.local(2026, 3, 1) }
  let(:to) { Time.zone.local(2026, 3, 31) }
  let(:space) { create(:space, name: "Alpha") }
  let!(:stays) { person("Stan Stays", gender: "Female") }
  let!(:left) { person("Lee Left", gender: "Other", email: "lee.left@uottawa.ca") }

  def person(name, **attrs)
    create(:user, :student, name: name, created_at: march10, **attrs)
  end

  def rows(package, sheet)
    c18_xlsx_sheets(package.to_stream.read).fetch(sheet).map do |row|
      row.dup.tap { |cells| cells.pop while !cells.empty? && cells.last.nil? }
    end
  end

  let(:welding) { create(:training, name_en: "Welding") }

  def session_led_by(instructor, *trainees)
    session = create(:training_session, user: instructor, space: space, created_at: march10, training: welding)
    session.users = trainees
    session
  end

  def certify(session, *users)
    users.each { |user| create(:certification, user: user, training_session: session, created_at: march10) }
  end

  describe "a training session's workbook", mutant_expression: ReportMutantExpressions::SESSION do
    let!(:session) { session_led_by(create(:user, :staff, name: "Ina Instructor"), stays, left) }

    it "lists and counts a trainee whose account is deleted, without the email, and a live one with it" do
      left.soft_delete!

      report = rows(described_class.generate_training_session_report(session.id), "Report")

      expect(report).to include(["Number of Trainees", 2])
      expect(report.drop(9).map { |name, email| [name, email.presence] })
        .to contain_exactly(["Stan Stays", stays.email], ["Lee Left (deleted account)", nil])
    end

    it "lists the trainees by name, whatever order they enrolled in" do
      session.users = [person("zed Zimmer"), left, stays, person("amy Adams")]
      left.soft_delete!

      report = rows(described_class.generate_training_session_report(session.id), "Report")

      expect(report.drop(9).map(&:first))
        .to eq(["amy Adams", "Lee Left (deleted account)", "Stan Stays", "zed Zimmer"])
    end

    it "marks an instructor whose account is deleted" do
      session.user.soft_delete!

      report = rows(described_class.generate_training_session_report(session.id), "Report")

      expect(report).to include(["Instructor", "Ina Instructor (deleted account)"])
    end

    it "writes the mark in English whatever the language of the download" do
      left.soft_delete!

      report = I18n.with_locale(:fr) { described_class.generate_training_session_report(session.id) }

      expect(rows(report, "Report").flatten).to include("Lee Left (deleted account)")
    end
  end

  describe "the trainings workbook", mutant_expression: ReportMutantExpressions::TRAININGS do
    let!(:session) { session_led_by(create(:user, :admin, name: "Ina Instructor"), stays, left) }

    it "counts an attendee whose account is deleted" do
      left.soft_delete!

      report = rows(described_class.generate_trainings_report(from, to), "Report")

      expect(report).to include(["Welding", 1, 2])
      expect(report.last.last).to eq(2)
    end

    it "marks an instructor whose account is deleted, and only that one" do
      other = session_led_by(create(:user, :admin, name: "Olu Other"), stays)
      other.update_columns(created_at: march10 + 1.day)
      session.user.soft_delete!

      package = I18n.with_locale(:fr) { described_class.generate_trainings_report(from, to) }
      report = rows(package, "Report")

      expect(report.last(2).map { |row| row[3] }).to eq(["Ina Instructor (deleted account)", "Olu Other"])
    end
  end

  describe "the training attendees workbook", mutant_expression: ReportMutantExpressions::ATTENDEES do
    let!(:session) { session_led_by(create(:user, :admin, name: "Ina Instructor"), stays, left) }

    before { certify(session, stays, left) }

    it "marks an attendee and an instructor whose account is deleted, the other cells as stored" do
      left.soft_delete!
      session.user.soft_delete!

      report = rows(described_class.generate_training_attendees_report(from, to), "Report - Alpha")
      listed = report.select { |row| row[1].to_s.end_with?("@uottawa.ca") }

      expect(listed.map { |row| row.values_at(0, 1, 4) }).to contain_exactly(
        ["Stan Stays", stays.email, "Ina Instructor (deleted account)"],
        ["Lee Left (deleted account)", "lee.left@uottawa.ca", "Ina Instructor (deleted account)"]
      )
    end
  end

  describe "the certifications workbook", mutant_expression: ReportMutantExpressions::CERTIFICATIONS do
    it "counts the certificate of a deleted account" do
      certify(session_led_by(create(:user, :admin), stays, left), stays, left)
      left.soft_delete!

      report = rows(described_class.generate_certifications_report(from, to), "Alpha")

      expect(report.last.last(2)).to eq([1, 2])
    end
  end

  describe "the new users workbook", mutant_expression: ReportMutantExpressions::NEW_USERS do
    before { left.soft_delete! }

    let(:package) { described_class.generate_new_users_report(from, to) }

    it "marks the name of a deleted account in the user list, the other cells as stored" do
      listed = rows(package, "Report").select { |row| row[2].to_s.include?("@") }

      expect(listed.map { |row| row.first(4) }).to eq(
        [["Stan Stays", stays.username, stays.email, "Female"],
         ["Lee Left (deleted account)", left.username, "lee.left@uottawa.ca", "Other"]]
      )
    end

    it "counts a deleted account in the total and in each group" do
      expect(rows(package, "Demographics")).to include(["Total new users", 2], ["Undergrad", 2], ["Other", 1])
      expect(rows(package, "Faculties")).to include(["Engineering", 2], ["Total", 2])
    end
  end

  describe "the visitors workbook", mutant_expression: ReportMutantExpressions::VISITORS do
    it "counts the visits of a deleted account in the totals and in each group" do
      [stays, left].each { |user| create(:lab_session, space: space, user: user, created_at: march10) }
      left.soft_delete!

      report = rows(described_class.generate_visitors_report(from, to), "Alpha")

      expect(report).to include(["Undergrad", 2, nil, 2], ["Other", 1], ["Engineering", 2, nil, 2])
    end
  end

  describe "the present users workbook", mutant_expression: ReportMutantExpressions::PRESENT_USERS do
    it "marks a person whose account is deleted, without the email, and lists a live one with it" do
      [stays, left].each do |user|
        create(:lab_session, space: space, user: user, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.from_now)
      end
      left.soft_delete!

      report = rows(described_class.generate_space_present_users_report(space.id), "Report")

      expect(report.drop(4).map { |name, email| [name, email.presence] })
        .to contain_exactly(["Stan Stays", stays.email], ["Lee Left (deleted account)", nil])
    end
  end

  describe "the new projects workbook", mutant_expression: ReportMutantExpressions::NEW_PROJECTS do
    let!(:project) { create(:repository, owner: stays, title: "Robot", created_at: march10) }

    before { project.users << stays << left }

    def project_line
      rows(described_class.generate_new_projects_report(from, to), "Report").find { |row| row.first == "Robot" }
    end

    it "lists a member whose account is deleted, marked" do
      left.soft_delete!

      expect(project_line[1].split(", ")).to contain_exactly("Stan Stays", "Lee Left (deleted account)")
    end

    it "links a project that still shows although its owner's account is deleted" do
      stays.soft_delete!

      expect(project_line[2]).to eq("/#{stays.username}/#{project.id}")
    end
  end
end
