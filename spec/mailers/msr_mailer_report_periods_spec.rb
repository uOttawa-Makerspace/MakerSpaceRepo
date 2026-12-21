# frozen_string_literal: true

require "rails_helper"

# The period each scheduled report mail covers, and the recipients, subjects and attachments of the
# report and help mails, pinned by what is delivered.
RSpec.describe MsrMailer, type: :mailer,
                          mutant_expression: ["MsrMailer#send_cdel_monthly_report",
                                              "MsrMailer#send_training_report",
                                              "MsrMailer#send_monthly_report",
                                              "MsrMailer#send_weekly_report",
                                              "MsrMailer#attach_reports",
                                              "MsrMailer#print_failed",
                                              "MsrMailer#issue_email"] do
  include ActiveSupport::Testing::TimeHelpers

  # Wednesday 2026-12-16, noon Eastern.
  let(:now) { Time.zone.local(2026, 12, 16, 12, 0) }

  # Every text of a delivered workbook, read from the archive.
  def workbook_text(mail, filename)
    Zip::File.open_buffer(StringIO.new(mail.attachments[filename].body.decoded))
             .select { |part| part.name.end_with?(".xml") }
             .map { |part| part.get_input_stream.read }
             .join("\n")
  end

  def sign_up(name, at)
    create(:user, :regular_user, name: name, created_at: at)
  end

  # One new user just outside each end of the period and one just inside each end.
  def sign_up_around(first_day, last_day)
    sign_up("Before Person", first_day.beginning_of_day - 1.minute)
    sign_up("First Person", first_day.beginning_of_day + 1.minute)
    sign_up("Last Person", last_day.end_of_day - 1.minute)
    sign_up("After Person", last_day.end_of_day + 1.minute)
  end

  def expect_new_users_between(mail, first_day, last_day)
    text = workbook_text(mail, "NewMakerRepoUsers.xlsx")
    expect(text).to include("First Person", "Last Person", first_day.to_s, last_day.to_s)
    expect(text).not_to include("Before Person", "After Person")
  end

  describe "the scheduled report periods" do
    it "weekly report covers last Monday to last Sunday" do
      sign_up_around(Date.new(2026, 12, 7), Date.new(2026, 12, 13))

      mail = travel_to(now) { MsrMailer.send_weekly_report(["a@example.com"]).message }

      expect_new_users_between(mail, Date.new(2026, 12, 7), Date.new(2026, 12, 13))
    end

    it "monthly report covers the whole previous calendar month" do
      sign_up_around(Date.new(2026, 11, 1), Date.new(2026, 11, 30))

      mail = travel_to(now) { MsrMailer.send_monthly_report(["a@example.com"]).message }

      expect_new_users_between(mail, Date.new(2026, 11, 1), Date.new(2026, 11, 30))
    end

    it "monthly report takes the previous month in the app time zone at a month boundary" do
      # 2026-12-01 02:00 UTC is still 2026-11-30 21:00 Eastern
      sign_up_around(Date.new(2026, 10, 1), Date.new(2026, 10, 31))

      mail = travel_to(Time.utc(2026, 12, 1, 2, 0)) { MsrMailer.send_monthly_report(["a@example.com"]).message }

      expect_new_users_between(mail, Date.new(2026, 10, 1), Date.new(2026, 10, 31))
    end

    it "training report lists the attendees certified last week, from Monday to Sunday" do
      training = create(:training)
      session = create(:training_session, training: training, space: create(:space))
      {
        "Before Person" => Time.zone.local(2026, 12, 6, 23, 59),
        "First Person" => Time.zone.local(2026, 12, 7, 0, 1),
        "Last Person" => Time.zone.local(2026, 12, 13, 23, 58),
        "After Person" => Time.zone.local(2026, 12, 14, 0, 1)
      }.each do |name, at|
        create(:certification, user: sign_up(name, 1.year.ago), training_session: session, training: training,
                               space: session.space, created_at: at)
      end

      mail = travel_to(now) { MsrMailer.send_training_report(["a@example.com"]).message }
      text = workbook_text(mail, "TrainingAttendees.xlsx")

      expect(text).to include("First Person", "Last Person", "2026-12-07", "2026-12-13")
      expect(text).not_to include("Before Person", "After Person")
    end
  end

  describe "the delivered report mails" do
    {
      send_weekly_report: ["Weekly Reports", %w[NewMakerRepoUsers.xlsx Visitors.xlsx TrainingAttendees.xlsx]],
      send_monthly_report: ["Monthly Reports", %w[NewMakerRepoUsers.xlsx Visitors.xlsx TrainingAttendees.xlsx]],
      send_training_report: ["Training Reports", %w[TrainingAttendees.xlsx]]
    }.each do |mailer_method, (subject, names)|
      it "#{mailer_method} has the subject, recipients and named attachments" do
        mail = travel_to(now) { MsrMailer.public_send(mailer_method, ["a@example.com", "b@example.com"]).message }

        expect(mail.subject).to eq(subject)
        expect(mail.to).to eq(["makerspace@uottawa.ca"])
        expect(mail.bcc).to eq(["a@example.com", "b@example.com"])
        expect(mail.attachments.map(&:filename)).to eq(names)
        expect(mail.attachments.map(&:mime_type)).to all(eq(SpreadsheetFile::CONTENT_TYPE))
      end
    end

    it "builds each workbook with its own report" do
      training = create(:training)
      space = create(:space, name: "Report Space")
      session = create(:training_session, training: training, space: space, created_at: now - 7.days)
      student = sign_up("Report Person", 1.year.ago)
      create(:certification, user: student, training_session: session, training: training, space: space,
                             created_at: now - 7.days)
      create(:lab_session, space: space, user: student, created_at: now - 7.days,
                           sign_in_time: now - 7.days, sign_out_time: now - 7.days + 1.hour)

      mail = travel_to(now) { MsrMailer.send_weekly_report(["a@example.com"]).message }

      expect(workbook_text(mail, "NewMakerRepoUsers.xlsx")).to include("New Users Breakdown")
      expect(workbook_text(mail, "Visitors.xlsx")).to include("Report Space")
      expect(workbook_text(mail, "TrainingAttendees.xlsx")).to include("Report Person")
    end
  end

  describe "send_cdel_monthly_report" do
    let(:reports) do
      [{ data: "a,b\n1,2\n", filename: "first" }, { data: "c\n3\n", filename: "second" }]
    end

    before { allow(CdelReportGenerator).to receive(:generate_all_reports).and_return(reports) }

    def build(**options)
      travel_to(now) { MsrMailer.send_cdel_monthly_report("cdel@example.com", **options).message }
    end

    it "covers the month given, from its first to its last day" do
      mail = build(month: Date.new(2026, 3, 15))

      expect(mail.subject).to eq("CDEL Reports from 2026-03-01 to 2026-03-31")
      expect(CdelReportGenerator).to have_received(:generate_all_reports)
        .with(Time.zone.local(2026, 3, 1).beginning_of_day, Time.zone.local(2026, 3, 31).end_of_day)
    end

    it "takes a month given as a time in the same way" do
      mail = build(month: Time.zone.local(2026, 2, 10, 9, 30))

      expect(mail.subject).to eq("CDEL Reports from 2026-02-01 to 2026-02-28")
    end

    it "ends a leap-year February on the 29th" do
      expect(build(month: Date.new(2028, 2, 1)).subject).to eq("CDEL Reports from 2028-02-01 to 2028-02-29")
    end

    it "covers last month, from its first instant to its last, when no month is given" do
      mail = build

      expect(mail.subject).to eq("CDEL Reports from 2026-11-01 to 2026-11-30")
      expect(CdelReportGenerator).to have_received(:generate_all_reports)
        .with(Time.zone.local(2026, 11, 1).beginning_of_day, Time.zone.local(2026, 11, 30).end_of_day)
    end

    it "goes to the recipient with an empty body and one csv attachment per report" do
      mail = build(month: Date.new(2026, 3, 1))

      expect(mail.to).to eq(["cdel@example.com"])
      expect(mail.bcc).to be_blank
      expect(mail.body.decoded).to eq("")
      expect(mail.attachments.map(&:filename)).to eq(%w[first second])
      expect(mail.attachments.map(&:mime_type)).to all(eq("text/csv"))
      expect(mail.attachments.map { |a| a.body.decoded }).to eq(reports.map { |r| r[:data] })
    end

    it "sends no attachments when there are no reports" do
      allow(CdelReportGenerator).to receive(:generate_all_reports).and_return([])

      expect(build(month: Date.new(2026, 3, 1)).attachments).to be_empty
    end
  end

  describe "print_failed" do
    let(:user) { create(:user, :regular_user, name: "Pat Printer", username: "patp", email: "pat@example.com") }
    let(:printer) { create(:printer, number: "01", printer_type: create(:printer_type, :UM2P)) }

    before do
      JobOrderMessage.print_failed.update!(
        message: "[PRINT_OWNER_NAME] ([PRINT_OWNER_USERNAME]): printer [PRINTER_NUMBER] stopped. [STAFF_NOTES]"
      )
    end

    it "goes to the print owner with the team in reply-to and the repo address in bcc" do
      mail = described_class.print_failed(printer, user, "nozzle clogged").message

      expect(mail.to).to eq(["pat@example.com"])
      expect(mail.reply_to).to eq(["makerspace@uottawa.ca"])
      expect(mail.bcc).to eq(["uottawa.makerepo@gmail.com"])
      expect(mail.subject).to eq("Your 3D print on #{printer.number} has failed")
    end

    it "fills the stored message with the printer, owner and staff notes" do
      body = described_class.print_failed(printer, user, "nozzle clogged").message.body.decoded

      expect(body).to include("Pat Printer (patp): printer #{printer.name} stopped. nozzle clogged")
    end

    it "shows the message as text, with markup in the notes made harmless" do
      body = described_class.print_failed(printer, user, "<script>alert(1)</script>ok").message.body.decoded

      expect(body).not_to include("script")
      expect(body).to include("ok")
    end

    it "is written in the language of the print owner" do
      french = create(:user, :regular_user, email: "pat-fr@example.com", locale: "fr")

      mail = described_class.print_failed(printer, french, "nozzle").message

      expect(mail.subject).to eq("Votre impression 3D sur l'imprimante #{printer.number} a échoué")
    end
  end

  describe "issue_email" do
    let(:user) { create(:user, :regular_user, name: "Ada Reporter", username: "adar", email: "ada@example.com") }

    def issue(*args, **options)
      described_class.issue_email("Ada", user.email, "Broken page", "It is broken", *args, **options).message
    end

    it "goes only to the reporter, with the subject they typed in the title" do
      mail = issue(false)

      expect(mail.to).to eq(["ada@example.com"])
      expect(mail.cc).to be_blank
      expect(mail.bcc).to be_blank
      expect(mail.subject).to eq("Issue Report | Broken page")
    end

    it "shows the name, subject and comments, and no account, contact or version unless given" do
      body = issue(false).body.decoded

      expect(body).to include("Ada").and include("Broken page").and include("It is broken")
      expect(body).not_to include("adar")
      expect(body).not_to include("Contact")
      expect(body).not_to include("Version")
    end

    it "is written in the language of the reporter" do
      french = create(:user, :regular_user, email: "ada-fr@example.com", locale: "fr")

      mail = described_class.issue_email("Ada", french.email, "Broken page", "It is broken", false).message

      expect(mail.subject).to eq("Signalement de problème | Broken page")
    end

    it "shows the account and version when given" do
      body = issue(false, "9.8.7", account: user).body.decoded

      expect(body).to include("Ada Reporter (adar, ada@example.com)")
      expect(body).to include("9.8.7")
    end

    it "shows the contact address typed when sharing it, else the account address" do
      typed = issue(true, contact_email: "typed@example.com").body.decoded
      fallback = issue(true, contact_email: "").body.decoded
      hidden = issue(false, contact_email: "typed@example.com").body.decoded

      expect(typed).to include("typed@example.com")
      expect(fallback).to include("ada@example.com")
      expect(hidden).not_to include("typed@example.com")
    end
  end
end
