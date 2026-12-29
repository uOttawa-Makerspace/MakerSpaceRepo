# frozen_string_literal: true

require "rails_helper"

# Chunk 18: CdelReportGenerator returns { data: <csv string>, filename: } (also
# used by the periodic MsrMailer, whose delivery is pinned in the mailer specs).
RSpec.describe CdelReportGenerator do
  let(:from) { Date.new(2026, 3, 1) }
  let(:to) { Date.new(2026, 3, 31) }
  let(:march_10) { Time.utc(2026, 3, 10, 15) }

  it "generate_all_reports returns visitors, certifications and new users in that order" do
    reports = described_class.generate_all_reports(from, to)
    expect(reports.map { |r| r[:filename] }).to eq(
      %w[CEED_visitors_dump-2026-03-01-2026-03-31.csv
         CEED_certifications_dump-2026-03-01-2026-03-31.csv
         CEED_new_users_dump-2026-03-01-2026-03-31.csv]
    )
    expect(reports).to all(include(:data, :filename))
  end

  it "with no data every report is just its header row" do
    described_class.generate_all_reports(from, to).first(2).each do |report|
      expect(CSV.parse(report[:data]).size).to eq(1)
    end
  end

  it "visitors drops lab sessions without a user or a space (inner joins) and orders by created_at" do
    space = create(:space, name: "S1")
    first = create(:user, :student, name: "First Visitor")
    second = create(:user, :student, name: "Second Visitor")
    create(:lab_session, space: space, user: second, created_at: march_10 + 1.day)
    create(:lab_session, space: space, user: first, created_at: march_10)
    LabSession.new(user: first, created_at: march_10).save!(validate: false) # no space
    rows = CSV.parse(described_class.generate_visitors_report(from, to)[:data])
    expect(rows.size).to eq(3)
    expect(rows[1][1]).to eq("First Visitor")
    expect(rows[2][1]).to eq("Second Visitor")
  end

  it "visitors and certifications are listed oldest first, whichever way round their rows were created" do
    space = create(:space, name: "S1")
    session = create(:training_session, space: space)
    { "Middle" => 1, "Oldest" => 0, "Newest" => 2 }.each do |name, days|
      user = create(:user, :student, name: name)
      at = march_10 + days.days
      create(:lab_session, space: space, user: user, created_at: at)
      create(:certification, user: user, training_session: session, created_at: at)
    end

    reports = [described_class.generate_visitors_report(from, to),
               described_class.generate_certifications_report(from, to)]

    expect(reports.map { |report| CSV.parse(report[:data]).drop(1).map { |row| row[1] } })
      .to eq([%w[Oldest Middle Newest]] * 2)
  end

  it "visitors renders NULL columns as empty fields and the range is inclusive of the 'to' date's midnight" do
    user = create(:user, :student)
    create(:lab_session, user: user, created_at: march_10, sign_in_time: nil, sign_out_time: nil)
    row = CSV.parse(described_class.generate_visitors_report(from, to)[:data])[1]
    expect(row[-2..]).to eq([nil, nil])
  end

  it "reads Date arguments as whole days in Toronto and keeps a mailer's month window as given" do
    # 21:00 on Feb 28 in Toronto is March 1 in UTC; 23:30 on March 31 is April 1
    early = create(:user, :student, created_at: Time.zone.local(2026, 2, 28, 21))
    late = create(:user, :student, created_at: Time.zone.local(2026, 3, 31, 23, 30))
    names = ->(report) { CSV.parse(report[:data]).drop(1).map { |r| r[1] } }
    expect(names.call(described_class.generate_new_users_report(from, to))).to eq([late.name])
    month = Time.zone.local(2026, 3, 1)
    expect(names.call(described_class.generate_new_users_report(month, month.end_of_month))).to eq([late.name])
    expect(names.call(described_class.generate_new_users_report(from - 1, to))).to eq([early.name, late.name])
  end

  it "new_users filename uses to_date, the others use the raw argument in the name" do
    expect(described_class.generate_new_users_report(from.to_datetime, to.to_datetime)[:filename])
      .to eq("CEED_new_users_dump-2026-03-01-2026-03-31.csv")
    expect(described_class.generate_visitors_report(from.to_datetime, to.to_datetime)[:filename])
      .to start_with("CEED_visitors_dump-2026-03-01T00:00:00")
  end

  it "writes a text field that starts like a formula with a leading quote, and leaves other fields as they are" do
    user = create(:user, :student, created_at: march_10)
    user.update_columns(name: '=HYPERLINK("http://example.test","x")', how_heard_about_us: "+1+1",
                        use: "-2", program: "@SUM(1)", email: "plain@example.test")
    header, row = CSV.parse(described_class.generate_new_users_report(from, to)[:data])
    field = header.zip(row).to_h
    expect(field.values_at("users.name", "users.how_heard_about_us", "users.use", "users.program"))
      .to eq(["'=HYPERLINK(\"http://example.test\",\"x\")", "'+1+1", "'-2", "'@SUM(1)"])
    expect(field.values_at("users.id", "users.email", "users.confirmed"))
      .to eq([user.id.to_s, "plain@example.test", user.confirmed.to_s])
    expect(field["users.created_at"]).to eq(user.created_at.to_s)
  end

  it "keeps the visits, certifications and sign-up of a soft-deleted user in the reports" do
    space = create(:space, name: "S1")
    user = create(:user, :student, name: "Deleted Visitor", created_at: march_10)
    create(:lab_session, space: space, user: user, created_at: march_10)
    create(:certification, :basic_training, user_id: user.id, created_at: march_10)
    user.soft_delete!
    visitors, certifications, new_users = described_class.generate_all_reports(from, to).map { |r| CSV.parse(r[:data]) }
    expect(visitors.size).to eq(2)
    expect(visitors[1][1]).to eq("Deleted Visitor (deleted account)")
    expect(certifications.size).to eq(2)
    expect(certifications[1][1]).to eq("Deleted Visitor (deleted account)")
    expect(new_users.flatten).to include(user.username)
  end

  it "marks the name cell of a deleted account only, a name like a formula still quoted" do
    create(:user, :student, name: "Stan Stays", created_at: march_10)
    gone = create(:user, :student, name: "=Lee", email: "lee.left@uottawa.ca", created_at: march_10 + 1.hour)
    gone.soft_delete!

    csv = I18n.with_locale(:fr) { described_class.generate_new_users_report(from, to)[:data] }
    header, stays, left = CSV.parse(csv)

    expect(stays[1]).to eq("Stan Stays")
    field = header.zip(left).to_h
    expect(field.values_at("users.name", "users.email", "users.username"))
      .to eq(["'=Lee (deleted account)", "lee.left@uottawa.ca", gone.username])
    expect(header).not_to include("users.deleted")
  end

  describe "the columns of each report" do
    let(:user_columns) { %w[users.id users.name users.email users.identity users.student_id users.program] }
    let(:person) do
      create(:user, :student, name: "Report Person", email: "report.person@uottawa.ca", student_id: "100000001",
                              program: "Test Program", created_at: march_10)
    end

    def header_and_row(report)
      header, row = CSV.parse(report[:data])
      [header, header.zip(row).to_h]
    end

    it "visitors has the user columns, then the space name and the sign in and sign out times" do
      space = create(:space, name: "Space One")
      create(:lab_session, space: space, user: person, created_at: march_10,
                           sign_in_time: Time.utc(2026, 3, 10, 14), sign_out_time: Time.utc(2026, 3, 10, 16))
      lab = LabSession.sole
      header, field = header_and_row(described_class.generate_visitors_report(from, to))
      expect(header).to eq(user_columns + %w[spaces.name lab_sessions.sign_in_time lab_sessions.sign_out_time])
      expect(field).to include(
        "users.id" => person.id.to_s, "users.name" => "Report Person", "users.email" => "report.person@uottawa.ca",
        "users.identity" => "undergrad", "users.student_id" => "100000001", "users.program" => "Test Program",
        "spaces.name" => "Space One", "lab_sessions.sign_in_time" => lab.sign_in_time.to_s,
        "lab_sessions.sign_out_time" => lab.sign_out_time.to_s
      )
    end

    it "certifications has the user columns, then the space, course, level, session date, training and skill" do
      session = create(:training_session, :basic_training, course: "Course One", level: "Beginner",
                                                           created_at: march_10)
      create(:certification, user: person, training_session: session, training: session.training, created_at: march_10)
      header, field = header_and_row(described_class.generate_certifications_report(from, to))
      expect(header).to eq(
        user_columns + %w[spaces.name training_sessions.course training_sessions.level training_sessions.created_at
                          trainings.name skills.name]
      )
      expect(field).to include(
        "users.id" => person.id.to_s, "users.name" => "Report Person", "users.email" => "report.person@uottawa.ca",
        "users.identity" => "undergrad", "users.student_id" => "100000001", "users.program" => "Test Program",
        "spaces.name" => session.space.name, "training_sessions.course" => "Course One",
        "training_sessions.level" => "Beginner", "training_sessions.created_at" => session.created_at.to_s,
        "trainings.name" => session.training.name, "skills.name" => session.training.skill.name
      )
    end

    it "new users has the user columns, then username, dates, use, how they heard and confirmed" do
      person.update!(last_signed_in_time: Time.utc(2026, 3, 11, 12), last_seen_at: Time.utc(2026, 3, 12, 12),
                     use: "personal", how_heard_about_us: "a friend", confirmed: true)
      header, field = header_and_row(described_class.generate_new_users_report(from, to))
      person.reload
      expect(header).to eq(
        user_columns + %w[users.username users.created_at users.last_signed_in_time users.last_seen_at users.use
                          users.how_heard_about_us users.confirmed]
      )
      expect(field).to include(
        "users.id" => person.id.to_s, "users.name" => "Report Person", "users.email" => "report.person@uottawa.ca",
        "users.identity" => "undergrad", "users.student_id" => "100000001", "users.program" => "Test Program",
        "users.username" => person.username, "users.created_at" => person.created_at.to_s,
        "users.last_signed_in_time" => person.last_signed_in_time.to_s,
        "users.last_seen_at" => person.last_seen_at.to_s,
        "users.use" => "personal", "users.how_heard_about_us" => "a friend", "users.confirmed" => "true"
      )
    end
  end

  describe "which rows each report lists, and in what order" do
    let(:names) { ->(report, column = 1) { CSV.parse(report[:data]).drop(1).map { |row| row[column] } } }

    it "visitors lists only the visits made in the period" do
      space = create(:space)
      inside = create(:user, :student, name: "Inside Visitor")
      outside = create(:user, :student, name: "Outside Visitor")
      create(:lab_session, space: space, user: inside, created_at: march_10)
      create(:lab_session, space: space, user: outside, created_at: Time.utc(2026, 5, 10))
      expect(names.call(described_class.generate_visitors_report(from, to))).to eq(["Inside Visitor"])
    end

    it "certifications lists only those made in the period, oldest first" do
      session = create(:training_session, :basic_training)
      make = lambda do |name, at|
        user = create(:user, :student, name: name)
        create(:certification, user: user, training_session: session, training: session.training, created_at: at)
      end
      make.call("Second Certified", march_10 + 1.day)
      make.call("First Certified", march_10)
      make.call("Outside Certified", Time.utc(2026, 5, 10))
      expect(names.call(described_class.generate_certifications_report(from, to)))
        .to eq(["First Certified", "Second Certified"])
    end

    it "certifications drops a certification whose session has no space (inner join)" do
      session = build(:training_session, :basic_training, space: nil)
      session.save!(validate: false)
      create(:certification, user: create(:user, :student), training_session: session, training: session.training,
                             created_at: march_10)
      expect(CSV.parse(described_class.generate_certifications_report(from, to)[:data]).size).to eq(1)
    end

    it "new users lists the sign-ups of the period, oldest first" do
      create(:user, :student, name: "Second Signup", created_at: march_10 + 1.day)
      create(:user, :student, name: "First Signup", created_at: march_10)
      create(:user, :student, name: "Outside Signup", created_at: Time.utc(2026, 5, 10))
      expect(names.call(described_class.generate_new_users_report(from, to))).to eq(["First Signup", "Second Signup"])
    end
  end
end
