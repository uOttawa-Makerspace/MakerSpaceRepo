# frozen_string_literal: true

require "rails_helper"

# Characterization of the workbook contents ReportGenerator builds, beyond the
# representative checks in report_generator_spec.rb: every sheet, row and header
# for populated data, the edge ranges, and the helper methods that no
# controller action calls any more.
RSpec.describe ReportGenerator do
  include Chunk18Helpers
  include ActiveSupport::Testing::TimeHelpers

  let(:march_10) { Time.utc(2026, 3, 10, 15, 0, 0) }
  let(:from) { Time.zone.local(2026, 3, 1) }
  let(:to) { Time.zone.local(2026, 3, 31) }

  # { sheet name => rows }, each row without its trailing empty cells.
  def grid(package)
    c18_xlsx_sheets(package.to_stream.read).transform_values do |rows|
      rows.map { |row| row.dup.tap { |r| r.pop while !r.empty? && r.last.nil? } }
    end
  end

  # Splits a sheet at its blank spacer rows.
  def blocks(rows)
    rows.slice_when { |a, _| a.empty? }.map { |b| b.reject(&:empty?) }
  end

  # Runs the example with the server's local zone set away from the
  # application zone (Toronto), so a time printed in the server's zone shows.
  def self.on_a_server_in_another_zone
    around do |example|
      server_zone = ENV.fetch("TZ", nil)
      ENV["TZ"] = "Asia/Tokyo"
      example.run
    ensure
      ENV["TZ"] = server_zone
    end
  end

  def student(name, **attrs)
    create(:user, :student, name: name, created_at: march_10, **attrs)
  end

  # The user's uOEng record, with the faculty code uOEng gave and the faculty it maps to (nil for a
  # code the app does not know).
  def uoeng_record(user, faculty_code, faculty)
    UoengProfile.create!(user: user, faculty_code: faculty_code, faculty: faculty, source: "email", checked_at: march_10)
  end

  describe ".generate_visitors_report", mutant_expression: ReportMutantExpressions::VISITORS do
    let!(:alpha) { create(:space, name: "Alpha") }
    let!(:beta) { create(:space, name: "Beta") }

    before do
      gina = student("Gina Genie", gender: "Female")
      gina.update_columns(faculty: "Génie")
      cam = create(:user, name: "Cam Community", created_at: march_10, gender: "Male")
      cam.update_columns(faculty: "", program: nil)
      mo = student("Mo Master", program: "Master of Arts", faculty: "Arts", gender: "Male")
      phil = student("Phil Doc", faculty: "Science", gender: "Other")
      phil.update_columns(program: "  ﻿PhD Physics")
      [[alpha, gina], [alpha, gina], [alpha, cam], [beta, mo], [beta, phil]].each do |space, user|
        create(:lab_session, space: space, user: user, created_at: march_10)
      end
      create(:lab_session, space: alpha, user: gina, created_at: Time.utc(2026, 4, 2))
    end

    let(:sheets) { grid(described_class.generate_visitors_report(from, to)) }

    it "has the overview, one sheet per visited space and a Programs sheet" do
      expect(sheets.keys).to match_array(%w[Report Alpha Beta Programs])
      expect(sheets["Report"].first(8)).to eq(
        [["Visitors"], ["From", "2026-03-01"], ["To", "2026-03-31"], [], ["Overview"],
         ["CEED-Wide unique visitors", 4], ["CEED-Wide total visitors", 5], []]
      )
    end

    it "overview: identity, gender, faculty, identity-by-faculty and department tables" do
      b = blocks(sheets["Report"])
      identity, gender, faculty, identity_faculty, department = b[2..6]
      expect(identity.first).to eq(["Identity", "Distinct Users", nil, "Total Visits"])
      expect(identity.drop(1)).to contain_exactly(["Community member", 1, nil, 1], ["Undergrad", 3, nil, 4])
      expect(gender).to eq([%w[Gender Count], ["Female", 1], ["Male", 2], ["Other", 1]])
      expect(faculty.first).to eq(["Faculty", "Distinct Users", nil, "Total Visits"])
      # Génie is merged into Engineering and the blank faculty shows as None
      expect(faculty.drop(1)).to contain_exactly(
        ["None", 1, nil, 1], ["Engineering", 1, nil, 2], ["Science", 1, nil, 1], ["Arts", 1, nil, 1]
      )
      expect(identity_faculty.first).to eq(["Identity", "Distinct Users", nil, "Total Visits", nil, "Faculty"])
      expect(identity_faculty.drop(1)).to contain_exactly(
        ["Community member", 1, nil, 1, nil, "None"], ["Undergrad", 1, nil, 2, nil, "Engineering"],
        ["Undergrad", 1, nil, 1, nil, "Science"], ["Undergrad", 1, nil, 1, nil, "Arts"]
      )
      expect(department.first).to eq(["Department", "Distinct Users", nil, "Total Visits", nil, "Level"])
      expect(department.drop(1)).to contain_exactly(
        ["Other Departments", 1, nil, 1, nil, "Doctorate"], ["Other Departments", 1, nil, 1, nil, "Masters"],
        ["Other Departments", 1, nil, 1, nil, "None"], ["EECS", 1, nil, 2, nil, "Bachelors"]
      )
    end

    it "lists genders, and a department's levels, alphabetically whoever visited first" do
      gamma = create(:space, name: "Gamma")
      { "Male" => "Master of Civil Engineering", "Female" => "BASc in Civil Engineering" }.each do |gender, program|
        user = student("Civil #{gender}", gender: gender, program: program)
        create(:lab_session, space: gamma, user: user, created_at: march_10)
      end
      b = blocks(grid(described_class.generate_visitors_report(from, to))["Gamma"])
      expect(b[3].drop(1).map(&:first)).to eq(%w[Female Male])
      expect(b[6].drop(1).map { |row| row[5] }).to eq(%w[Bachelors Masters])
    end

    it "keeps a French faculty other than Génie as stored and leaves a missing faculty blank" do
      gamma = create(:space, name: "Gamma")
      %w[Éducation Education].each do |name|
        user = student("Ed #{name}")
        user.update_columns(faculty: name)
        create(:lab_session, space: gamma, user: user, created_at: march_10)
      end
      nobody = student("No Faculty")
      nobody.update_columns(faculty: nil)
      create(:lab_session, space: gamma, user: nobody, created_at: march_10)
      b = blocks(grid(described_class.generate_visitors_report(from, to))["Gamma"])
      expect(b[4].drop(1)).to contain_exactly(["Éducation", 1, nil, 1], ["Education", 1, nil, 1], [nil, 1, nil, 1])
      expect(b[5].drop(1).map { |row| row[5] }).to contain_exactly("Éducation", "Education", nil)
    end

    it "shows visitors with a missing identity as None and a blank one blank" do
      gamma = create(:space, name: "Gamma")
      { "Nil Identity" => nil, "Blank Identity" => "" }.each do |name, identity|
        user = student(name)
        user.update_columns(identity: identity)
        create(:lab_session, space: gamma, user: user, created_at: march_10)
      end
      b = blocks(grid(described_class.generate_visitors_report(from, to))["Gamma"])
      expect(b[2].drop(1)).to contain_exactly(["None", 1, nil, 1], [nil, 1, nil, 1])
      expect(b[5].drop(1).map(&:first)).to contain_exactly("None", nil)
    end

    it "counts visitors with a missing gender as Unknown, after the stored genders" do
      gamma = create(:space, name: "Gamma")
      %w[Nora Nils].each do |name|
        user = student("#{name} Nogender", gender: "Male")
        user.update_columns(gender: nil)
        create(:lab_session, space: gamma, user: user, created_at: march_10)
      end
      book = grid(described_class.generate_visitors_report(from, to))
      expect(blocks(book["Gamma"])[3]).to eq([%w[Gender Count], ["Unknown", 2]])
      expect(blocks(book["Report"])[3]).to eq([%w[Gender Count], ["Female", 1], ["Male", 2], ["Other", 1], ["Unknown", 2]])
    end

    it "a space sheet repeats the tables for that space only" do
      b = blocks(sheets["Beta"])
      expect(b[1]).to eq([["Report for Beta"]])
      expect(b[2].drop(1)).to contain_exactly(["Undergrad", 2, nil, 2])
      expect(b[3]).to eq([%w[Gender Count], ["Male", 1], ["Other", 1]])
      expect(b[4].drop(1)).to contain_exactly(["Science", 1, nil, 1], ["Arts", 1, nil, 1])
      expect(b[6].drop(1)).to contain_exactly(
        ["Other Departments", 1, nil, 1, nil, "Doctorate"], ["Other Departments", 1, nil, 1, nil, "Masters"]
      )
    end

    context "when some visitors have a uOEng record" do
      before do
        vera = student("Vera Verified", faculty: "Arts", gender: "Female")
        uoeng_record(vera, "GENIE", "Engineering")
        uma = student("Uma Unmapped", faculty: "Science", gender: "Female")
        uoeng_record(uma, "XYZ", nil)
        [vera, vera, uma].each { |user| create(:lab_session, space: beta, user: user, created_at: march_10) }
      end

      it "counts a visitor under the uOEng faculty when there is one, otherwise under their own, with the same totals" do
        b = blocks(sheets["Report"])
        expect(sheets["Report"][5..6]).to eq([["CEED-Wide unique visitors", 6], ["CEED-Wide total visitors", 8]])
        expect(b[4].drop(1)).to contain_exactly(
          ["None", 1, nil, 1], ["Engineering", 2, nil, 4], ["Science", 2, nil, 2], ["Arts", 1, nil, 1]
        )
        expect(b[5].drop(1)).to contain_exactly(
          ["Community member", 1, nil, 1, nil, "None"], ["Undergrad", 2, nil, 4, nil, "Engineering"],
          ["Undergrad", 2, nil, 2, nil, "Science"], ["Undergrad", 1, nil, 1, nil, "Arts"]
        )
        expect(blocks(sheets["Beta"])[4].drop(1)).to contain_exactly(
          ["Science", 2, nil, 2], ["Arts", 1, nil, 1], ["Engineering", 1, nil, 2]
        )
      end
    end

    it "Programs sheet strips leading non-word characters and files blank programs under None" do
      expect(sheets["Programs"]).to eq(
        [["program", "Distinct Users", nil, "Total Visits"],
         ["BASc in Software Engineering", 1, nil, 2], ["Master of Arts", 1, nil, 1],
         ["None", 1, nil, 1], ["PhD Physics", 1, nil, 1]]
      )
    end

    it "counts the visits from the first to the last instant of the range" do
      [from - 1.second, from, to].each do |at|
        create(:lab_session, space: beta, user: create(:user, :student), created_at: at)
      end
      rows = grid(described_class.generate_visitors_report(from, to))["Report"]
      expect(rows).to include(["CEED-Wide total visitors", 7])
    end

    it "Programs sheet counts a program once however it is padded, and a blank one under None" do
      ["  ((Master of Arts  ", ""].each do |program|
        user = student("Padded #{program.length}")
        user.update_columns(program: program)
        create(:lab_session, space: alpha, user: user, created_at: march_10)
      end
      expect(sheets["Programs"]).to include(["Master of Arts", 2, nil, 2], ["None", 2, nil, 2])
    end

    it "counts a visit created on the last instant of the end date but not the next day" do
      create(:lab_session, space: beta, user: create(:user, :student), created_at: Time.utc(2026, 3, 31, 23, 59, 59))
      rows = grid(described_class.generate_visitors_report(from, DateTime.new(2026, 3, 31).end_of_day))["Report"]
      expect(rows).to include(["CEED-Wide total visitors", 6])
      midnight = grid(described_class.generate_visitors_report(from, to))["Report"]
      expect(midnight).to include(["CEED-Wide total visitors", 5])
    end
  end

  # The readers that load these workbooks by position see the same rows in the
  # same places on every download: the rows follow the order the records were
  # created in, not the order the database happens to return them in. A record
  # changed after a later one was created (as a sign-out changes a visit) stays
  # in its place.
  describe "row order" do
    let!(:zeta) { create(:space, name: "Zeta") }
    let!(:alpha) { create(:space, name: "Alpha") }
    let!(:first) { student("First Grad", identity: "grad", faculty: "Science", program: "PhD Physics", gender: "Male") }
    let!(:second) { student("Second Under", faculty: "Arts", program: "BASc in Software Engineering", gender: "Female") }

    before do
      first_visit = create(:lab_session, space: zeta, user: first, created_at: march_10)
      create(:lab_session, space: alpha, user: second, created_at: march_10)
      first_visit.update_columns(sign_out_time: march_10 + 1.hour)
      first.update_columns(last_seen_at: march_10)
      zeta.update_columns(name: "Zeta")
    end

    it "visitors: the space sheets and every group follow the first visit to each",
       mutant_expression: ReportMutantExpressions::VISITORS do
      book = grid(described_class.generate_visitors_report(from, to))
      expect(book.keys).to eq(%w[Report Zeta Alpha Programs])
      identity, _gender, faculty, identity_faculty, department = blocks(book["Report"])[2..6]
      expect(identity.drop(1).map(&:first)).to eq(%w[Grad Undergrad])
      expect(faculty.drop(1).map(&:first)).to eq(%w[Science Arts])
      expect(identity_faculty.drop(1).map { |row| row.values_at(0, 5) }).to eq([%w[Grad Science], %w[Undergrad Arts]])
      expect(department.drop(1).map(&:first)).to eq(["Other Departments", "EECS"])
    end

    it "new users: the user list, the identities and the departments follow the users' creation",
       mutant_expression: ReportMutantExpressions::NEW_USERS do
      book = grid(described_class.generate_new_users_report(from, to))
      report = book["Report"]
      expect(report[(report.index { |row| row.first == "Overview" } + 1)..].first(2)).to eq([["grad", 1], ["undergrad", 1]])
      expect(report.last(2).map(&:first)).to eq(["First Grad", "Second Under"])
      expect(blocks(book["Faculties"])[2].drop(2).map(&:first)).to eq(["Other Departments", "EECS"])
    end

    it "new users: the faculties and the levels of study in alphabetical order of the stored value, a missing one last",
       mutant_expression: ReportMutantExpressions::NEW_USERS do
      { "Telfer" => "community_member", "Medicine" => nil, nil => "faculty_member", "" => "unknown" }.each do |faculty, identity|
        student("Faculty #{faculty || "missing"}").update_columns(faculty: faculty, identity: identity)
      end
      book = grid(described_class.generate_new_users_report(from, to))
      expect(blocks(book["Faculties"])[1].drop(2)).to eq(
        [["None", 1], ["Arts", 1], ["Medicine", 1], ["Science", 1], ["Telfer", 1], [nil, 1], ["Total", 6]]
      )
      expect(blocks(book["Demographics"])[3].drop(1)).to eq(
        [["Community member", 1], ["Faculty member", 1], ["Grad", 1], ["Undergrad", 1], ["Unknown", 1], ["None", 1]]
      )
    end

    it "new users: programs with the same count in alphabetical order, a missing one last",
       mutant_expression: ReportMutantExpressions::NEW_USERS do
      student("Third Arts", program: "Master of Arts")
      student("Fourth None").update_columns(program: nil)
      programs = blocks(grid(described_class.generate_new_users_report(from, to))["Faculties"])[3]
      expect(programs.drop(1)).to eq(
        [["BASc in Software Engineering", 1], ["Master of Arts", 1], ["PhD Physics", 1], [nil, 1]]
      )
    end
  end

  describe ".generate_trainings_report", mutant_expression: ReportMutantExpressions::TRAININGS do
    let!(:alpha) { create(:space, name: "Alpha") }
    let(:laser) { create(:training, name_en: "Laser", name: "Laser") }
    let(:saw) { create(:training, name_en: "Saw", name: "Saw") }

    on_a_server_in_another_zone

    it "summarises per training, then lists every session with its instructor, Toronto time and attendee count" do
      teacher = create(:user, :staff, name: "Ina Instructor")
      busy = create(:training_session, space: alpha, training: laser, user: teacher, course: "MCG1", created_at: march_10)
      busy.users << create(:user, name: "A One") << create(:user, name: "B Two")
      create(:training_session, space: alpha, training: saw, user: teacher, created_at: march_10 + 1.day)
                                 .users << create(:user, name: "C Three")
      rows = grid(described_class.generate_trainings_report(from, to))["Report"]
      expect(rows.first(5)).to eq(
        [["Trainings"], ["From", "2026-03-01"], ["To", "2026-03-31"], [],
         ["Training", "Session Count", "Total Attendees"]]
      )
      expect(rows[5..6]).to contain_exactly(["Laser", 1, 2], ["Saw", 1, 1])
      expect(rows[7]).to eq([])
      expect(rows[8]).to eq(%w[Training Level Course Instructor Date Facility] + ["Attendee Count"])
      expect(rows[9..]).to contain_exactly(
        ["Laser", "Beginner", "MCG1", "Ina Instructor", "2026-03-10 11:00", "Alpha", 2],
        ["Saw", "Beginner", nil, "Ina Instructor", "2026-03-11 11:00", "Alpha", 1]
      )
    end

    it "counts no attendees for a session nobody attended" do
      create(:training_session, space: alpha, training: laser, created_at: march_10)
      create(:training_session, space: alpha, training: laser, created_at: march_10 + 1.hour)
        .users << create(:user)
      rows = grid(described_class.generate_trainings_report(from, to))["Report"]
      expect(rows[5]).to eq(["Laser", 2, 1])
      expect(rows[8..].map(&:last)).to contain_exactly(0, 1)
    end

    it "leaves the facility blank for a session without a space" do
      session = create(:training_session, space: alpha, training: saw, created_at: march_10)
      session.update_columns(space_id: nil)
      rows = grid(described_class.generate_trainings_report(from, to))["Report"]
      expect(rows.last[5]).to be_nil
    end

    def session_courses
      rows = grid(described_class.generate_trainings_report(from, to))["Report"]
      header = rows.index { |row| row.first(2) == %w[Training Level] }
      rows.drop(header + 1).map { |row| row[2] }
    end

    # Each course's session, created in this order, last changed so many days after March 10.
    def sessions_changed(rows)
      rows.each do |course, created_at, changed|
        create(:training_session, space: alpha, training: laser, course: course, created_at: created_at)
          .update_columns(updated_at: march_10 + changed.days)
      end
    end

    it "lists the sessions oldest first, whenever each was last changed" do
      sessions_changed([["Second", march_10 + 1.day, 9], ["Third", march_10 + 2.days, 3], ["First", march_10, 1]])
      expect(session_courses).to eq(%w[First Second Third])
    end

    it "lists sessions created at the same time in the order they were made" do
      sessions_changed([["One", march_10, 1], ["Two", march_10, 2], ["Three", march_10, 3]])
      expect(session_courses).to eq(%w[One Two Three])
    end

    it "lists the trainings of the summary in the order of their first session" do
      [[laser, 1, 9], [saw, 0, 1]].each do |training, created, changed|
        create(:training_session, space: alpha, training: training, created_at: march_10 + created.days)
          .update_columns(updated_at: march_10 + changed.days)
      end
      rows = grid(described_class.generate_trainings_report(from, to))["Report"]
      expect(rows[5..6].map(&:first)).to eq(%w[Saw Laser])
    end

    it "takes the sessions from the first to the last instant of the range" do
      { "After" => to + 1.second, "Last" => to, "Third" => march_10 + 1.day, "Before" => from - 1.second,
        "Second" => march_10, "First" => from }.each do |course, at|
        create(:training_session, space: alpha, training: laser, course: course, created_at: at)
      end
      rows = grid(described_class.generate_trainings_report(from, to))["Report"]
      expect(rows[5]).to eq(["Laser", 4, 0])
      expect(rows[8..].map { |row| row[2] }).to contain_exactly("First", "Second", "Third", "Last")
    end

    it "keeps a training name that looks like a number as text in the summary" do
      numbered = create(:training, name: "2024", name_en: "2024")
      create(:training_session, space: alpha, training: numbered, created_at: march_10)
      expect(grid(described_class.generate_trainings_report(from, to))["Report"][5]).to eq(["2024", 1, 0])
    end

    it "with nothing in the range has only the two header rows" do
      rows = grid(described_class.generate_trainings_report(from, to))["Report"]
      expect(rows).to eq(
        [["Trainings"], ["From", "2026-03-01"], ["To", "2026-03-31"], [],
         ["Training", "Session Count", "Total Attendees"], [],
         ["Training", "Level", "Course", "Instructor", "Date", "Facility", "Attendee Count"]]
      )
    end
  end

  describe ".generate_certifications_report", mutant_expression: ReportMutantExpressions::CERTIFICATIONS do
    let!(:alpha) { create(:space, name: "Alpha") }
    let(:laser) { create(:training, name: "Laser") }
    let(:saw) { create(:training, name: "Saw") }

    def cert(session, user_name)
      create(:certification, user: create(:user, name: user_name), training_session: session, training: session.training,
                             created_at: session.created_at)
    end

    before do
      course = create(:training_session, space: alpha, training: laser, course: "MCG1", created_at: march_10)
      open_laser = create(:training_session, space: alpha, training: laser, created_at: march_10 + 1.day)
      no_space = create(:training_session, space: alpha, training: saw, created_at: march_10 + 2.days)
      no_space.update_columns(space_id: nil)
      cert(course, "P1")
      cert(course, "P2")
      cert(open_laser, "P3")
      cert(no_space, "P4")
    end

    let(:sheets) { grid(described_class.generate_certifications_report(from, to)) }

    it "makes a sheet per space (the sessions without one under Unknown) and a total sheet" do
      expect(sheets.keys).to eq(%w[Alpha Unknown total])
    end

    it "per space: course columns (blank course is Open), sessions and certificates per training, a totals row" do
      expect(sheets["Alpha"]).to eq(
        [["Makerepo Certifications report"], ["Certifications granted in Alpha"], ["From", "2026-03-01"],
         ["To", "2026-03-31"], [],
         [nil, "MCG1", nil, "Open", nil, "Total"],
         ["Training", "Completed sessions", "Certs awarded", "Completed sessions", "Certs awarded",
          "Completed sessions", "Certs awarded"],
         ["Laser", 1, 2, 1, 1, 2, 3], ["Saw", 0, 0, 0, 0, 0, 0],
         ["Total", 1, 2, 1, 1, 2, 3]]
      )
    end

    it "the Unknown sheet holds the sessions without a space and its title says Unknown" do
      expect(sheets["Unknown"][1]).to eq(["Certifications granted in Unknown"])
      expect(sheets["Unknown"][7..]).to eq(
        [["Laser", 0, 0, 0, 0, 0, 0], ["Saw", 0, 0, 1, 1, 1, 1], ["Total", 0, 0, 1, 1, 1, 1]]
      )
    end

    it "the total sheet adds every space" do
      expect(sheets["total"][1]).to eq(["Certifications granted in total"])
      expect(sheets["total"][7..]).to eq(
        [["Laser", 1, 2, 1, 1, 2, 3], ["Saw", 0, 0, 1, 1, 1, 1], ["Total", 1, 2, 2, 2, 3, 4]]
      )
    end

    it "orders the space sheets by name descending, with the unknown sheet last and the total sheet after it" do
      beta = create(:space, name: "Beta")
      cert(create(:training_session, space: beta, training: saw, created_at: march_10), "P5")
      expect(sheets.keys).to eq(%w[Beta Alpha Unknown total])
    end

    it "lists the trainings by name and the courses in that order, each training apart under the same course" do
      welding = create(:training, name: "Welding")
      drill = create(:training, name: "Drill")
      beta = create(:space, name: "Beta")
      { welding => "ZZZ1", drill => "BBB1" }.each do |training, course|
        cert(create(:training_session, space: beta, training: training, course: course, created_at: march_10), course)
      end
      cert(create(:training_session, space: beta, training: welding, course: "AAA1", created_at: march_10), "Q1")
      cert(create(:training_session, space: beta, training: drill, course: "AAA1", created_at: march_10), "Q2")
      rows = sheets["Beta"]
      expect(rows[5].compact).to eq(%w[AAA1 BBB1 MCG1 Open ZZZ1 Total])
      expect(rows[7..].map(&:first)).to eq(%w[Drill Laser Saw Welding Total])
      expect(rows[7]).to eq(["Drill", 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 2, 2])
    end

    it "puts a training's courses in course order, whichever space each was held in" do
      anvil = create(:training, name: "Anvil")
      { alpha => "YYY1", create(:space, name: "Beta") => "AAA0" }.each do |space, course|
        cert(create(:training_session, space: space, training: anvil, course: course, created_at: march_10), course)
      end
      expect(sheets["total"][5].compact).to eq(%w[AAA0 YYY1 MCG1 Open Total])
    end

    it "counts the sessions from the first to the last instant of the range" do
      saws = [from - 1.second, from, to, to + 1.second].map do |at|
        create(:training_session, space: alpha, training: saw, course: "EDGE", created_at: at)
      end
      saws.each_with_index { |session, i| cert(session, "E#{i}") }
      expect(sheets["total"].last.last(2)).to eq([5, 6])
    end

    it "with no certificates in the range is a single total sheet with only a Total row" do
      rows = grid(described_class.generate_certifications_report(DateTime.new(2019, 1, 1), DateTime.new(2019, 1, 31)))
      expect(rows.keys).to eq(["total"])
      expect(rows["total"].last).to eq(["Total", 0, 0])
    end
  end

  describe ".generate_new_users_report", mutant_expression: ReportMutantExpressions::NEW_USERS do
    on_a_server_in_another_zone

    let(:new_users_header) do
      ["Name", "Username", "Email", "Gender", "Identity", "Faculty", "Year of Study", "Student ID", "Joined on",
       "Student number"]
    end

    before do
      gina = student("Gina Genie", gender: "Female")
      gina.update_columns(faculty: "Génie", email: "gina@uottawa.ca", username: "gina")
      cam = create(:user, name: "Cam Community", created_at: march_10, gender: "Male",
                          email: "cam@uottawa.ca", username: "cam")
      cam.update_columns(faculty: "", program: "", year_of_study: nil)
      student("Mo Master", program: "Master of Arts", faculty: "Arts", gender: "Male",
                           email: "mo@uottawa.ca", username: "mo")
      student("Phil Doc", program: "PhD Physics", faculty: "Science", gender: "Other",
                          email: "phil@uottawa.ca", username: "phil")
      create(:user, name: "Early Bird", created_at: Time.utc(2026, 2, 1))
    end

    let(:sheets) { grid(described_class.generate_new_users_report(from, to)) }

    it "has Demographics, Faculties and Report sheets" do
      expect(sheets.keys).to eq(%w[Demographics Faculties Report])
    end

    it "Demographics: total, year of study (a missing year as Unknown), level and gender" do
      rows = sheets["Demographics"]
      expect(rows[0..9]).to eq(
        [["New Users Breakdown"], ["From", "2026-03-01"], ["To", "2026-03-31"], [],
         ["Total new users", 4], [], ["Year of Study"], [2020, 3], ["Unknown", 1], []]
      )
      expect(rows[10]).to eq(["Level of Study"])
      expect(rows[11..12]).to contain_exactly(["Undergrad", 3], ["Community member", 1])
      expect(rows[13..]).to eq([[], ["Gender"], ["Female", 1], ["Male", 2], ["Other", 1]])
    end

    it "Faculties: Génie counted as Engineering, a blank one as None, every other faculty as stored" do
      student("Eli Engineer").update_columns(faculty: "Engineering")
      student("Edna Educ").update_columns(faculty: "Éducation")
      student("Ed Educ").update_columns(faculty: "Education")
      faculty = blocks(grid(described_class.generate_new_users_report(from, to))["Faculties"])[1]
      expect(faculty.first(2)).to eq([["By Faculty"], ["Faculty", "New Users"]])
      # the rows add up to the total
      expect(faculty[2..]).to contain_exactly(
        ["Arts", 1], ["Science", 1], ["None", 1], ["Engineering", 2], ["Éducation", 1], ["Education", 1], ["Total", 7]
      )
    end

    it "Faculties: departments by level, then programs ordered by count, a blank program as Blank - No Program" do
      rows = blocks(sheets["Faculties"])
      department = rows[2]
      expect(department[0..1]).to eq([["By Department"], ["Department", "New Users", nil, "Level"]])
      expect(department[2..]).to contain_exactly(
        ["EECS", 1, nil, "Bachelors"], ["Other Departments", 1, nil, "Masters"],
        ["Other Departments", 1, nil, "Doctorate"], ["Other Departments", 1, nil, "None"]
      )
      programs = rows[3]
      expect(programs.first).to eq(["By program"])
      expect(programs.drop(1)).to contain_exactly(
        ["BASc in Software Engineering", 1], ["Master of Arts", 1], ["PhD Physics", 1], ["Blank - No Program", 1]
      )
    end

    it "Report: identity counts as stored, then the user table in the columns it has always had" do
      rows = sheets["Report"]
      expect(rows.first(3)).to eq([["New Users"], ["From", "2026-03-01"], ["To", "2026-03-31"]])
      expect(rows).to include(["Overview"], ["undergrad", 3], ["community_member", 1])
      header = rows.index { |r| r.first == "Name" }
      # the readers load these columns by position: the first nine headers are
      # as they have always been, the join date sits in the eighth column, and
      # the student number is added after them
      expect(rows[header]).to eq(new_users_header)
      body = rows[(header + 1)..]
      expect(body.size).to eq(4)
      gina = User.find_by(username: "gina")
      expect(body.find { |r| r.first == "Gina Genie" }).to eq(
        ["Gina Genie", "gina", "gina@uottawa.ca", "Female", "undergrad", "Génie", 2020,
         "2026-03-10 11:00", nil, gina.student_id]
      )
      expect(body.find { |r| r.first == "Cam Community" }).to eq(
        ["Cam Community", "cam", "cam@uottawa.ca", "Male", "community_member", nil, nil, "2026-03-10 11:00"]
      )
    end

    context "when some new users have a uOEng record" do
      before do
        uoeng_record(student("Vera Verified", faculty: "Arts", username: "vera"), "GENIE", "Engineering")
        uoeng_record(student("Uma Unmapped", faculty: "Science", username: "uma"), "XYZ", nil)
      end

      let(:book) { grid(described_class.generate_new_users_report(from, to)) }

      it "Faculties: counts a user under the uOEng faculty when there is one, otherwise under their own, with the same total" do
        faculty = blocks(book["Faculties"])[1]
        expect(faculty[2..]).to contain_exactly(
          ["Arts", 1], ["Science", 2], ["None", 1], ["Engineering", 2], ["Total", 6]
        )
        expect(book["Demographics"][4]).to eq(["Total new users", 6])
      end

      it "Report: the Faculty column shows the uOEng faculty when there is one, otherwise the user's own, under the same headers" do
        rows = book["Report"]
        header = rows.index(new_users_header)
        body = rows[(header + 1)..]
        expect(body.size).to eq(6)
        expect(body.to_h { |r| [r[1], r[5]] }).to eq(
          "gina" => "Génie", "cam" => nil, "mo" => "Arts", "phil" => "Science", "vera" => "Engineering", "uma" => "Science"
        )
      end
    end

    it "Report: a student number keeps its leading zero" do
      student("Zed Zero", student_id: "012345678")
      rows = grid(described_class.generate_new_users_report(from, to))["Report"]
      expect(rows.find { |r| r.first == "Zed Zero" }.last).to eq("012345678")
    end

    it "Demographics: each year of study keeps its own count, in year order" do
      { "Alumni" => 2, "N/A" => 1, "" => 1, "10" => 1, "2" => 2, "1" => 1 }.each do |year, count|
        count.times { student("Year #{year}").update_columns(year_of_study_entered: year) }
      end
      rows = grid(described_class.generate_new_users_report(from, to))["Demographics"]
      years = blocks(rows)[2]
      expect(years).to eq(
        [["Year of Study"], [1, 1], [2, 2], [10, 1], [2020, 3], ["Alumni", 2], ["N/A", 1], ["Unknown", 2]]
      )
    end

    it "shows a missing identity as None on Demographics and as stored on Report" do
      student("Ivy Unknown").update_columns(identity: nil)
      student("Bea Blank").update_columns(identity: "")
      book = grid(described_class.generate_new_users_report(from, to))
      expect(book["Demographics"]).to include(["None", 1])
      expect(book["Report"].find { |row| row.first == "Ivy Unknown" }[4]).to be_nil
      expect(book["Report"].find { |row| row.first == "Bea Blank" }[4]).to be_blank
    end

    it "Demographics: counts users with a missing gender as Unknown, after the stored genders" do
      student("Nora Nogender").update_columns(gender: nil)
      rows = grid(described_class.generate_new_users_report(from, to))["Demographics"]
      expect(blocks(rows).last).to eq([["Gender"], ["Female", 1], ["Male", 2], ["Other", 1], ["Unknown", 1]])
    end

    it "Report: seven blank rows for the chart, the identity counts, a blank row, then the user table" do
      rows = sheets["Report"]
      expect(rows[3..9]).to all(be_empty)
      expect(rows[10..14]).to eq([["Overview"], ["undergrad", 3], ["community_member", 1], [], new_users_header])
    end

    it "Faculties: lists the most common program first" do
      create_list(:user, 2, :student, created_at: march_10, program: "PhD Physics")
      programs = blocks(grid(described_class.generate_new_users_report(from, to))["Faculties"])[3]
      expect(programs[1]).to eq(["PhD Physics", 3])
    end

    it "includes soft-deleted users and excludes users outside the range" do
      create(:user, name: "Gone Gary", created_at: march_10).soft_delete!
      expect(grid(described_class.generate_new_users_report(from, to))["Demographics"]).to include(["Total new users", 5])
    end

    it "an empty range still gives the three sheets with zero totals" do
      empty = grid(described_class.generate_new_users_report(DateTime.new(2019, 1, 1), DateTime.new(2019, 1, 2)))
      expect(empty["Demographics"]).to include(["Total new users", 0])
      expect(empty["Faculties"]).to include(["Total", 0])
      expect(empty["Report"].last).to eq(new_users_header)
    end
  end

  describe ".generate_training_attendees_report", mutant_expression: ReportMutantExpressions::ATTENDEES do
    on_a_server_in_another_zone

    let!(:alpha) { create(:space, name: "Alpha") }
    let(:laser) { create(:training, name_en: "Laser", name: "Laser") }

    let(:teacher) { create(:user, :staff, name: "Ina Instructor") }
    let(:lena) { create(:user, :student, name: "Lena Learner", email: "lena@uottawa.ca", student_id: "012345678") }

    def attend(user, session, at)
      create(:certification, user: user, training_session: session, training: session.training, created_at: at)
    end

    it "lists attendees, then monthly and weekly averages of attendees per session" do
      session = create(:training_session, space: alpha, training: laser, user: teacher, course: "MCG1", created_at: march_10)
      attend(lena, session, march_10)
      attend(create(:user, name: "Max Mate", email: "max@uottawa.ca"), session, march_10)
      rows = grid(described_class.generate_training_attendees_report(from, to))["Report - Alpha"]
      expect(rows.first(5)).to eq(
        [["Training Attendees - Alpha"], ["From", "2026-03-01"], ["To", "2026-03-31"], [],
         ["Student ID", "Name", "Email Address", "Certification Type", "Certification Date", "Instructor", "Course",
          "Facility", "Student number"]]
      )
      stamp = "2026-03-10 11:00" # Toronto time
      # the readers load these columns by position: each line starts under the
      # first header, as it always has, and the student number (leading zero
      # kept) follows the eight original columns
      expect(rows[5..6]).to contain_exactly(
        ["Lena Learner", "lena@uottawa.ca", "Laser", stamp, "Ina Instructor", "MCG1", "Alpha", nil, "012345678"],
        ["Max Mate", "max@uottawa.ca", "Laser", stamp, "Ina Instructor", "MCG1", "Alpha"]
      )
      expect(rows[8..9]).to eq([["Month", "March"], ["Month average of attendees per sessions", 2]])
      expect(rows[11]).to eq(
        ["Week", "2026-02-23 to 2026-03-01", "2026-03-02 to 2026-03-08", "2026-03-09 to 2026-03-15",
         "2026-03-16 to 2026-03-22", "2026-03-23 to 2026-03-29", "2026-03-30 to 2026-04-05"]
      )
      expect(rows[12]).to eq(["Week average of attendees per sessions", 0, 0, 2, 0, 0, 0])
    end

    it "a month without certificates averages 0.0, and averages have one decimal place" do
      first = create(:training_session, space: alpha, training: laser, created_at: march_10)
      second = create(:training_session, space: alpha, training: laser, created_at: march_10 + 1.day)
      attend(lena, first, march_10)
      attend(create(:user), first, march_10)
      attend(create(:user), second, march_10 + 1.day)
      package = described_class.generate_training_attendees_report(from, Time.zone.local(2026, 4, 30))
      rows = grid(package)["Report - Alpha"]
      month = rows.index { |r| r.first == "Month" }
      expect(rows[month]).to eq(["Month", "March", "April"])
      # 3 certificates over 2 sessions; April has none
      expect(rows[month + 1]).to eq(["Month average of attendees per sessions", 1.5, 0.0])
      expect(rows[month + 1].drop(1)).to all(be_a(Float))
      styles = package.workbook.styles
      averages = package.workbook.worksheets.first.rows.select { |r| r.cells.first&.value.to_s.include?("average") }
      expect(averages.size).to eq(2)
      formats = averages.flat_map { |r| r.to_a.drop(1) }.map do |cell|
        num_fmt_id = styles.cellXfs[cell.style].numFmtId
        styles.numFmts.find { |f| f.numFmtId == num_fmt_id }&.formatCode
      end
      expect(formats).to all(eq("0.0"))
    end

    it "a custom range has a column for every month it overlaps, the partial ones at both ends included" do
      march = create(:training_session, space: alpha, training: laser, created_at: march_10)
      attend(lena, march, march_10)
      april = create(:training_session, space: alpha, training: laser, created_at: Time.utc(2026, 4, 10, 15))
      attend(lena, april, Time.utc(2026, 4, 10, 15))
      attend(create(:user), april, Time.utc(2026, 4, 10, 15))
      rows = grid(described_class.generate_training_attendees_report(Time.zone.local(2026, 3, 5), Time.zone.local(2026, 4, 20)))
      sheet = rows["Report - Alpha"]
      month = sheet.index(["Month", "March", "April"])
      expect(month).to be_present
      expect(sheet[month + 1]).to eq(["Month average of attendees per sessions", 1, 2])
    end

    it "names each month without its year, as it always has, so a range over a year repeats a month name" do
      session = create(:training_session, space: alpha, training: laser, created_at: Time.utc(2027, 1, 15, 15))
      attend(lena, session, Time.utc(2027, 1, 15, 15))
      sheet = grid(described_class.generate_training_attendees_report(Time.zone.local(2026, 12, 1), Time.zone.local(2027, 12, 31)))["Report - Alpha"]
      month = sheet.index { |r| r.first == "Month" }
      expect(sheet[month]).to eq(["Month", "December", *Date::MONTHNAMES.drop(1)])
      expect(sheet[month + 1]).to eq(["Month average of attendees per sessions", 0.0, 1.0, *[0.0] * 11])
    end

    it "a range within one month has that month's column, and a column for every week it overlaps" do
      session = create(:training_session, space: alpha, training: laser, created_at: march_10)
      attend(lena, session, march_10)
      sheet = grid(described_class.generate_training_attendees_report(Time.zone.local(2026, 3, 5), Time.zone.local(2026, 3, 20)))["Report - Alpha"]
      expect(sheet).to include(["Month", "March"], ["Month average of attendees per sessions", 1])
      expect(sheet).to include(
        ["Week", "2026-03-02 to 2026-03-08", "2026-03-09 to 2026-03-15", "2026-03-16 to 2026-03-22"],
        ["Week average of attendees per sessions", 0, 1, 0]
      )
    end

    it "the last days of the range fall in the week that holds them" do
      session = create(:training_session, space: alpha, training: laser, created_at: Time.utc(2026, 4, 29, 12))
      attend(lena, session, Time.utc(2026, 4, 29, 12))
      sheet = grid(described_class.generate_training_attendees_report(from, Time.zone.local(2026, 4, 30)))["Report - Alpha"]
      week = sheet.find { |r| r.first == "Week" }
      expect(week.last).to eq("2026-04-27 to 2026-05-03")
      expect(sheet.last).to eq(["Week average of attendees per sessions"] + [0] * (week.size - 2) + [1])
    end

    it "puts a certificate made just after local midnight on April 1 in April, across the March clock change" do
      session = create(:training_session, space: alpha, training: laser, created_at: march_10)
      attend(lena, session, Time.zone.local(2026, 4, 1, 0, 30))
      attend(create(:user), session, Time.zone.local(2026, 3, 31, 23, 30))
      package = described_class.generate_training_attendees_report(Time.zone.local(2026, 3, 1), Time.zone.local(2026, 4, 30))
      rows = grid(package)["Report - Alpha"]
      month = rows.index { |r| r.first == "Month" }
      expect(rows[month]).to eq(["Month", "March", "April"])
      expect(rows[month + 1]).to eq(["Month average of attendees per sessions", 1.0, 1.0])
    end

    it "leaves out a certificate earned through a project, which has no training session" do
      session = create(:training_session, space: alpha, training: laser, created_at: march_10)
      attend(lena, session, march_10)
      cert = create(:certification, user: lena, training_session: nil, created_at: march_10)
      create(:proficient_project_session, certification: cert, user: lena,
                                          proficient_project: create(:proficient_project), level: "Beginner")
      rows = grid(described_class.generate_training_attendees_report(from, to))
      expect(rows.keys).to eq(["Report - Alpha"])
      expect(rows["Report - Alpha"][5..].count { |r| r[0] == "Lena Learner" }).to eq(1)
    end

    it "labels a session with no training or no instructor Unknown" do
      session = create(:training_session, space: alpha, training: laser, user: teacher, created_at: march_10)
      attend(lena, session, march_10)
      session.update_columns(training_id: nil, user_id: nil)
      rows = grid(described_class.generate_training_attendees_report(from, to))["Report - Alpha"]
      expect(rows[5]).to eq(["Lena Learner", "lena@uottawa.ca", "Unknown",
                             session.created_at.in_time_zone("America/Toronto").strftime("%Y-%m-%d %H:%M"),
                             "Unknown", session.course, "Alpha", nil, "012345678"])
    end

    it "labels a certificate with no user Unknown" do
      session = create(:training_session, space: alpha, training: laser, user: teacher, course: "MCG1", created_at: march_10)
      cert = attend(lena, session, march_10)
      cert.update_columns(user_id: nil)
      rows = grid(described_class.generate_training_attendees_report(from, to))["Report - Alpha"]
      expect(rows[5]).to eq(["Unknown", nil, "Laser", "2026-03-10 11:00", "Ina Instructor", "MCG1", "Alpha"])
    end

    it "lists a sheet per space by name, then each space's lines by session time and by attendee name" do
      zeta = create(:space, name: "Zeta")
      attend(lena, create(:training_session, space: zeta, training: laser, created_at: march_10 - 1.day), march_10)
      later = create(:training_session, space: alpha, training: laser, course: "Later", created_at: march_10 + 1.day)
      earlier = create(:training_session, space: alpha, training: laser, course: "Earlier", created_at: march_10)
      attend(create(:user, name: "Abe Last"), later, march_10)
      ["Mia Second", "Zed Third", "Amy First"].each { |name| attend(create(:user, name: name), earlier, march_10) }
      book = grid(described_class.generate_training_attendees_report(from, to))
      expect(book.keys).to eq(["Report - Alpha", "Report - Zeta"])
      expect(book["Report - Alpha"][5..8].map { |row| row[0] }).to eq(["Amy First", "Mia Second", "Zed Third", "Abe Last"])
    end

    it "lists the certificates from the first to the last instant of the range, averaged to one decimal" do
      sessions = Array.new(3) { create(:training_session, space: alpha, training: laser, created_at: march_10) }
      { "Before" => from - 1.second, "First" => from, "Last" => to, "After" => to + 1.second }.each do |name, at|
        attend(create(:user, name: "#{name} Edge"), sessions.first, at)
      end
      sessions.each { |session| attend(create(:user), session, march_10) }
      rows = grid(described_class.generate_training_attendees_report(from, to))["Report - Alpha"]
      names = rows.map(&:first).grep(/ Edge\z/)
      expect(names).to contain_exactly("First Edge", "Last Edge")
      month = rows.index { |row| row.first == "Month" }
      # 5 certificates over 3 sessions
      expect(rows[month + 1].last).to eq(1.7)
    end

    it "starts and ends its month columns on the Toronto days of the range, the last day included" do
      attend(lena, create(:training_session, space: alpha, training: laser, created_at: march_10), march_10)
      months = lambda do |first, last|
        create(:certification, training_session: TrainingSession.order(:id).first, created_at: first + 1.second)
        grid(described_class.generate_training_attendees_report(first, last))["Report - Alpha"]
          .find { |row| row.first == "Month" }.drop(1)
      end
      # 02:00 UTC on the first of a month is still the month before in Toronto
      expect(months.call(Time.utc(2026, 3, 1, 2), Time.utc(2026, 5, 1, 2))).to eq(%w[February March April])
      expect(months.call(Time.zone.local(2026, 3, 1), Time.zone.local(2026, 4, 1))).to eq(%w[March April])
    end

    it "a session without a space gets its own sheet named for an unknown space" do
      session = create(:training_session, space: alpha, training: laser, created_at: march_10)
      session.update_columns(space_id: nil)
      attend(lena, session, march_10)
      rows = grid(described_class.generate_training_attendees_report(from, to))
      expect(rows.keys).to eq(["Report - Unknown"])
      expect(rows["Report - Unknown"].first).to eq(["Training Attendees - Unknown"])
      expect(rows["Report - Unknown"][5]).to eq(["Lena Learner", "lena@uottawa.ca", "Laser",
                                          session.created_at.strftime("%Y-%m-%d %H:%M"), session.user.name,
                                          nil, nil, nil, "012345678"])
    end
  end

  describe ".generate_new_projects_report", mutant_expression: ReportMutantExpressions::NEW_PROJECTS do
    it "counts categories, equipment, licenses and share types, then lists each project" do
      one = create(:repository, title: "Robot Arm", created_at: march_10)
      create(:category, repository: one, name: "Robotics")
      create(:equipment, repository: one, name: "3D Printer")
      create(:equipment, repository: one, name: "Laser Cutter")
      two = create(:repository, title: "Lamp", created_at: march_10)
      create(:category, repository: two, name: "Robotics")
      create(:repository, created_at: Time.utc(2026, 5, 1))
      sheets = grid(described_class.generate_new_projects_report(from, to))
      expect(sheets.keys).to eq(%w[Statistics Report])
      stats = blocks(sheets["Statistics"])
      expect(stats[0]).to eq([["Various statistics"], ["From", "2026-03-01"], ["To", "2026-03-31"], ["Total New Projects", 2]])
      expect(stats[1]).to eq([["Categories"], ["Robotics", 2], ["Total", 2]])
      expect(stats[2].first).to eq(["Equipment usage"])
      expect(stats[2].drop(1)).to contain_exactly(["3D Printer", 1], ["Laser Cutter", 1], ["Total", 2])
      expect(stats[3]).to eq([["Licenses"], [nil, 2], ["Total", 2]])
      expect(stats[4]).to eq([["Share types"], ["public", 2], ["Total", 2]])
      report = sheets["Report"]
      expect(report[4]).to eq(%w[Title Users URL Categories])
      row = report.find { |r| r.first == "Robot Arm" }
      expect(row[2]).to end_with("/#{one.id}")
      expect(report.find { |r| r.first == "Lamp" }[3]).to eq("Robotics")
    end

    it "names every member and category of a project, and links its page" do
      project = create(:repository, title: "Arm", created_at: march_10)
      project.users = [create(:user, name: "Ann Ames"), create(:user, name: "Bob Burr")]
      create(:category, repository: project, name: "Robotics")
      create(:category, repository: project, name: "Art")
      rows = grid(described_class.generate_new_projects_report(from, to))["Report"]
      expect(rows.first(3)).to eq([["New Projects"], ["From", "2026-03-01"], ["To", "2026-03-31"]])
      title, users, url, categories = rows.last
      expect(title).to eq("Arm")
      expect(users.split(", ")).to contain_exactly("Ann Ames", "Bob Burr")
      expect(categories.split(", ")).to contain_exactly("Robotics", "Art")
      expect(url).to eq("/#{project.user_username}/#{project.id}")
    end

    it "takes the projects from the first to the last instant of the range" do
      { "Before" => from - 1.second, "First" => from, "Last" => to, "After" => to + 1.second }.each do |title, at|
        create(:repository, title: title, created_at: at)
      end
      rows = grid(described_class.generate_new_projects_report(from, to))["Report"]
      expect(rows[5..].map(&:first)).to contain_exactly("First", "Last")
    end

    it "with no projects has zero totals and only the header row" do
      sheets = grid(described_class.generate_new_projects_report(from, to))
      expect(sheets["Statistics"]).to include(["Total New Projects", 0], ["Categories"], ["Total", 0])
      expect(sheets["Report"].last).to eq(%w[Title Users URL Categories])
    end
  end

  describe ".generate_kit_purchased_report", mutant_expression: ReportMutantExpressions::KITS do
    it "is titled with its dates and takes the kits from the first to the last instant of the range" do
      { "Before" => from - 1.second, "First" => from, "Last" => to, "After" => to + 1.second }.each do |name, at|
        create(:project_kit, user: create(:user, name: name), created_at: at)
      end
      rows = grid(described_class.generate_kit_purchased_report(from, to))["Report"]
      expect(rows.first(3)).to eq([["Purchased kits"], ["From", "2026-03-01"], ["To", "2026-03-31"]])
      expect(rows[5..].map { |row| row[1] }).to contain_exactly("First", "Last")
    end

    it "lists delivered and undelivered kits with the buyer and a Delivered column" do
      project = create(:proficient_project, title: "Blinky")
      create(:project_kit, proficient_project: project, user: create(:user, name: "Kit Kat"), created_at: march_10)
      create(:project_kit, :delivered, proficient_project: project, user: create(:user, name: "Del Ivered"), created_at: march_10)
      rows = grid(described_class.generate_kit_purchased_report(from, to))["Report"]
      expect(rows[4]).to eq(["Kit name", "User", "Date", "Delivery Status"])
      expect(rows[5..].map { |r| [r[0], r[1], r[3]] }).to contain_exactly(
        ["Blinky", "Kit Kat", "Not yet delivered"], ["Blinky", "Del Ivered", "Delivered"]
      )
    end

    def buyers
      grid(described_class.generate_kit_purchased_report(from, to))["Report"].drop(5).map { |row| row[1] }
    end

    def kit_of(name, deleted: false)
      user = create(:user, name: name)
      create(:project_kit, user: user, created_at: march_10).tap { user.soft_delete! if deleted }
    end

    it "names a buyer whose account is deleted, marked as on the staff pages" do
      kit_of("Kit Kat")
      kit_of("Gone O'Brien", deleted: true)
      expect(buyers).to contain_exactly("Kit Kat", "Gone O'Brien (deleted account)")
    end

    it "writes the mark in the language of the headers, whatever the language of the person" do
      kit_of("Gone Buyer", deleted: true)
      I18n.with_locale(:fr) do
        expect(buyers).to eq(["Gone Buyer (deleted account)"])
        expect(I18n.locale).to eq(:fr)
      end
    end

    it "leaves the buyer blank for a kit without a user" do
      kit_of("Nobody").update_columns(user_id: nil)
      expect(buyers).to eq([nil])
    end

    it "takes no more queries for more kits" do
      queries = -> { count_queries { described_class.generate_kit_purchased_report(from, to) } }
      kit_of("One")
      kit_of("Two", deleted: true)
      few = queries.call
      kit_of("Three")
      kit_of("Four", deleted: true)
      kit_of("Five")
      expect(queries.call).to eq(few)
    end
  end

  describe ".generate_peak_hours_report" do
    it "an empty range lists one row per day, with no hour columns" do
      rows = grid(described_class.generate_peak_hours_report(DateTime.new(2026, 3, 1), DateTime.new(2026, 3, 2)))["Sheet1"]
      expect(rows[4]).to eq(["Date"])
      expect(rows[5..]).to eq([["2026-03-01"], ["2026-03-02"]])
    end

    it "counts from the start of the first day to the end of the last, under every hour in between" do
      day = ->(date, hour) { Time.zone.local(2026, 3, date, hour) }
      [day[8, 23], day[9, 0], day[10, 13], day[10, 4], day[11, 9], day[11, 23] + 3599, day[12, 0]].each do |at|
        create(:lab_session, sign_in_time: at, created_at: march_10)
      end
      rows = grid(described_class.generate_peak_hours_report(day[9, 12], day[11, 12]))["Sheet1"]
      expect(rows[4]).to eq(["Date", *(0..23).map { |hour| format("%02i:00", hour) }])
      expect(rows[5..].map { |row| [row.first, row.drop(1).sum] }).to eq(
        [["2026-03-09", 1], ["2026-03-10", 2], ["2026-03-11", 2]]
      )
    end

    it "starts its columns at the earliest hour of any day and ends them at the latest" do
      [[9, 14], [10, 8], [11, 19], [12, 11]].each do |date, hour|
        create(:lab_session, sign_in_time: Time.zone.local(2026, 3, date, hour), created_at: march_10)
      end
      report = described_class.generate_peak_hours_report(Time.zone.local(2026, 3, 9), Time.zone.local(2026, 3, 12))
      rows = grid(report)["Sheet1"]
      expect(rows[4].values_at(1, -1)).to eq(%w[08:00 19:00])
    end

    it "takes no columns from the visits just outside the listed days" do
      [[9, 22], [10, 12], [11, 3]].each do |date, hour|
        create(:lab_session, sign_in_time: Time.zone.local(2026, 3, date, hour), created_at: march_10)
      end
      day = Time.zone.local(2026, 3, 10)
      rows = grid(described_class.generate_peak_hours_report(day, day.end_of_day))["Sheet1"]
      expect(rows[4..]).to eq([%w[Date 12:00], ["2026-03-10", 1]])
    end

    it "an inverted range gives no day rows" do
      rows = grid(described_class.generate_peak_hours_report(to, from))["Sheet1"]
      expect(rows).to eq([["Visitors by Hour"], ["From", "2026-03-31"], ["To", "2026-03-01"], [], ["Date"]])
    end

    context "on a server in another time zone" do
      on_a_server_in_another_zone

      it "counts each visit under its hour and day in Toronto time" do
        create(:lab_session, sign_in_time: march_10, created_at: march_10)
        create(:lab_session, sign_in_time: Time.utc(2026, 3, 11, 2, 15), created_at: march_10)
        rows = grid(described_class.generate_peak_hours_report(DateTime.new(2026, 3, 10), DateTime.new(2026, 3, 11).end_of_day))["Sheet1"]
        # 15:00 UTC is 11:00 in Toronto, and 02:15 UTC on the 11th is 22:15 on the 10th
        expect(rows[4]).to eq(["Date", *(11..22).map { |h| "%02i:00" % h }])
        expect(rows[5]).to eq(["2026-03-10", 1, *[0] * 10, 1])
        expect(rows[6]).to eq(["2026-03-11", *[0] * 12])
      end

      it "lists the days from the From date to the To date, for a range that ends now in the Toronto evening" do
        # 21:00 in Toronto is 01:00 UTC on the next day
        rows = grid(described_class.generate_peak_hours_report(DateTime.new(2026, 3, 9), Time.zone.local(2026, 3, 10, 21)))["Sheet1"]
        expect(rows[2]).to eq(%w[To 2026-03-10])
        expect(rows[5..]).to eq([["2026-03-09"], ["2026-03-10"]])
      end

      it "counts only the visits of the listed days in Toronto, so every hour column belongs to a listed day" do
        # 01:00 UTC on the 10th is 21:00 on the 9th in Toronto, before the first
        # listed day; 02:00 UTC on the 11th is 22:00 on the 10th
        create(:lab_session, sign_in_time: Time.utc(2026, 3, 10, 1), created_at: march_10)
        create(:lab_session, sign_in_time: march_10, created_at: march_10)
        create(:lab_session, sign_in_time: Time.utc(2026, 3, 11, 2), created_at: march_10)
        rows = grid(described_class.generate_peak_hours_report(DateTime.new(2026, 3, 10), DateTime.new(2026, 3, 10).end_of_day))["Sheet1"]
        expect(rows[4]).to eq(["Date", *(11..22).map { |h| "%02i:00" % h }])
        expect(rows[5..]).to eq([["2026-03-10", 1, *[0] * 10, 1]])
      end

      it "adds up the visits of the hour that repeats when daylight saving time ends" do
        # 05:30 and 06:30 UTC on 2026-11-01 are both 01:30 in Toronto (EDT, then EST)
        create(:lab_session, sign_in_time: Time.utc(2026, 11, 1, 5, 30))
        create(:lab_session, sign_in_time: Time.utc(2026, 11, 1, 6, 30))
        rows = grid(described_class.generate_peak_hours_report(DateTime.new(2026, 11, 1), DateTime.new(2026, 11, 1).end_of_day))["Sheet1"]
        expect(rows[4..]).to eq([%w[Date 01:00], ["2026-11-01", 2]])
      end
    end
  end

  describe ".generate_space_present_users_report" do
    on_a_server_in_another_zone

    it "leaves out a visit that has not started yet" do
      space = create(:space)
      { "Here Now" => -1.hour, "Comes Later" => 1.hour }.each do |name, offset|
        create(:lab_session, space: space, user: create(:user, name: name),
                             sign_in_time: offset.from_now, sign_out_time: 2.hours.from_now)
      end
      rows = grid(described_class.generate_space_present_users_report(space.id))["Report"]
      expect(rows[4..].map(&:first)).to eq(["Here Now"])
    end

    it "stamps the report with the current time in Toronto and lists nobody when the space is empty" do
      # 03:30:45 UTC on the 11th is still the evening of the 10th in Toronto
      travel_to(Time.utc(2026, 3, 11, 3, 30, 45)) do
        space = create(:space)
        rows = grid(described_class.generate_space_present_users_report(space.id))["Report"]
        expect(rows).to eq([["Present Users"], ["Date", "2026-03-10 23:30:45"], [], %w[Name Email]])
      end
    end
  end

  describe "helpers no action calls" do
    it "title writes a bold underlined row; table_header writes a bold row" do
      package = Axlsx::Package.new
      package.workbook.add_worksheet(name: "S") do |sheet|
        described_class.title(sheet, "T")
        described_class.table_header(sheet, %w[A B])
        described_class.push_hash(sheet, { "k" => 1 })
      end
      expect(grid(package)["S"]).to eq([["T"], %w[A B], ["k", 1]])
    end
  end
end
