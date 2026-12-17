# frozen_string_literal: true

require "rails_helper"

# The report mails carry their workbooks as attachments with fixed file names.
RSpec.describe "MsrMailer report mails", type: :mailer,
                                         mutant_expression: ["MsrMailer#send_training_report",
                                                             "MsrMailer#send_weekly_report",
                                                             "MsrMailer#send_monthly_report"] do
  include ActiveJob::TestHelper

  before { ActionMailer::Base.deliveries.clear }

  def deliver(mailer_method)
    perform_enqueued_jobs { MsrMailer.public_send(mailer_method, ["boss@example.com"]).deliver_later }
    ActionMailer::Base.deliveries.last
  end

  # The part names inside the attachment, read as a zip archive.
  def workbook_parts(mail, filename)
    Zip::File.open_buffer(StringIO.new(mail.attachments[filename].body.decoded)).map(&:name)
  end

  {
    send_training_report: ["Training Reports", %w[TrainingAttendees.xlsx]],
    send_weekly_report: ["Weekly Reports", %w[NewMakerRepoUsers.xlsx Visitors.xlsx TrainingAttendees.xlsx]],
    send_monthly_report: ["Monthly Reports", %w[NewMakerRepoUsers.xlsx Visitors.xlsx TrainingAttendees.xlsx]]
  }.each do |mailer_method, (subject, filenames)|
    describe mailer_method do
      let(:mail) { deliver(mailer_method) }

      it "goes to the makerspace list with the recipients in bcc" do
        expect([mail.to, mail.bcc, mail.subject]).to eq([["makerspace@uottawa.ca"], ["boss@example.com"], subject])
      end

      it "labels every attachment with the registered xlsx content type" do
        types = mail.attachments.map { |attachment| attachment.content_type[/\A[^;]+/] }
        expect(types).to all(eq(SpreadsheetFile::CONTENT_TYPE))
      end

      it "attaches one readable workbook per report, under fixed names" do
        expect(mail.attachments.map(&:filename)).to eq(filenames)
        filenames.each { |name| expect(workbook_parts(mail, name)).to include("xl/workbook.xml") }
      end
    end
  end
end
