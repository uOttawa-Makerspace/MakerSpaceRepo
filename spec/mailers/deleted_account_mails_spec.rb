# frozen_string_literal: true

require "rails_helper"

# A deleted account is mailed nothing. A mail to somebody else that names it is still sent, with the name marked
# for staff. Every mail is queued while the account is live, then the account is deleted and the job runs.
RSpec.describe "Mails and deleted accounts", type: :mailer,
                                             mutant_expression: ["ApplicationMailer*", "JobOrderMailer*",
                                                                 "MsrMailer*", "DisplayUser*"] do
  include ActiveJob::TestHelper
  include JobOrderSpecHelpers

  before do
    seed_job_statuses!
    ActionMailer::Base.deliveries.clear
  end

  let(:member) { create(:user, :regular_user, name: "Pat Deleted") }
  let(:staff) { create(:user, :staff, name: "Sam Staff") }

  def delivered
    ActionMailer::Base.deliveries
  end

  def recipients
    delivered.flat_map { |mail| Array(mail.to) }
  end

  # Queues the mail, deletes the account, then runs the job.
  def deliver_after_deleting(account, mail)
    mail.deliver_later
    account.soft_delete!
    perform_enqueued_jobs
  end

  def html_of(mail)
    (mail.html_part || mail).body.decoded
  end

  describe "account mails" do
    let(:unconfirmed) { create(:user, :regular_user, confirmed: false) }

    {
      confirmation_email: lambda do |user|
        MsrMailer.confirmation_email(user, MailedLink.request(user, :email_confirmation))
      end,
      welcome_email: ->(user) { MsrMailer.welcome_email(user) },
      confirm_password_change: ->(user) { MsrMailer.confirm_password_change(user) },
      username_changed_email: ->(user) { MsrMailer.username_changed_email(user, "former") },
      email_changed_email: ->(user) { MsrMailer.email_changed_email(user, "former@example.com") },
      email_confirmation_email: lambda do |user|
        MsrMailer.email_confirmation_email("next@example.com", user,
                                           MailedLink.request(user, :email_change, new_email: "next@example.com"))
      end,
      forgot_password: ->(user) { MsrMailer.forgot_password(user.email, MailedLink.request(user, :password_reset)) },
      unlock_account: ->(user) { MsrMailer.unlock_account(user, MailedLink.request(user, :account_unlock)) },
      issue_email: ->(user) { MsrMailer.issue_email("Pat", user.email, "Broken", "It is broken", true, account: user) }
    }.each do |name, build|
      it "sends #{name} to a live account" do
        build.call(unconfirmed).deliver_later
        perform_enqueued_jobs
        expect(delivered.size).to eq(1)
      end

      it "drops #{name} when the account was deleted before the job ran" do
        deliver_after_deleting(unconfirmed, build.call(unconfirmed))
        expect(delivered).to be_empty
      end
    end

    it "sends a credit claim mail to the address of a live account" do
      cc_money = create(:cc_money, user: nil, linked: false)
      MsrMailer.send_cc_money_email(member.email, 10, MailedLink.request(cc_money, :cc_claim)).deliver_now
      expect(recipients).to eq([member.email])
    end

    # The buyer typed the address when they paid: the claim link reaches it, and whoever resends it is told the truth.
    it "still mails a credit claim to an address that a deleted account holds",
       mutant_expression: ["ApplicationMailer#mail", "MsrMailer*"] do
      cc_money = create(:cc_money, user: nil, linked: false)
      link = MailedLink.request(cc_money, :cc_claim)
      deliver_after_deleting(member, MsrMailer.send_cc_money_email(member.email, 10, link))
      expect(recipients).to eq([member.email])
    end

    it "still mails the monthly CDEL reports to their inbox when the account holding it is deleted",
       mutant_expression: ["ApplicationMailer#mail", "MsrMailer#send_cdel_monthly_report"] do
      create(:user, :regular_user, email: CdelReportJob::RECIPIENT).soft_delete!
      CdelReportJob.perform_now(month: "2026-08")
      expect(recipients).to eq([CdelReportJob::RECIPIENT])
      expect(Setting.get("cdel_report_sent:2026-08")).to eq("sent")
    end

    it "mails a live member's confirmation link to an address that a deleted account holds",
       mutant_expression: ["ApplicationMailer#mail", "MsrMailer*"] do
      former = member.email
      member.soft_delete!
      live = create(:user, :regular_user)
      link = MailedLink.request(live, :email_change, new_email: former)
      MsrMailer.email_confirmation_email(former, live, link).deliver_now
      expect(recipients).to eq([former])
      # for_account: and locale: are read by the mailer and never leave as mail headers.
      expect([delivered.first["for_account"], delivered.first["locale"]]).to eq([nil, nil])
    end

    it "still tells the old address about an email change when a deleted account holds it",
       mutant_expression: ["ApplicationMailer#mail", "MsrMailer*"] do
      former = member.email
      member.soft_delete!
      MsrMailer.email_changed_email(create(:user, :regular_user), former).deliver_now
      expect(recipients).to eq([former])
    end

    it "still copies the team on a help request whose sender was deleted" do
      deliver_after_deleting(member, MsrMailer.issue_email_copy_to_team("Pat", member.email, "Broken", "Text", true,
                                                                       account: member))
      expect(recipients).to eq(["uottawa.makerepo@gmail.com"])
      expect(html_of(delivered.first)).to include("Pat Deleted (deleted account) (")
    end
  end

  describe "training and project mails",
           mutant_expression: ["MsrMailer*", "MsrMailer#finishing_exam", "MsrMailer#exam_results_staff"] do
    let(:fixture) { build_exam_fixture(user: member) }
    let(:exam) { create(:exam, user: member, training_session: fixture[:session]) }
    let(:order_item) { create(:order_item, order: create(:order, :completed, user: member), admin_comments: "") }

    it "drops send_exam for a deleted trainee" do
      deliver_after_deleting(member, MsrMailer.send_exam(member, fixture[:session]))
      expect(delivered).to be_empty
    end

    it "drops finishing_exam for a deleted trainee" do
      deliver_after_deleting(member, MsrMailer.finishing_exam(member, exam, result: :passed))
      expect(delivered).to be_empty
    end

    it "drops finishing_exam for a trainee deleted before it was queued" do
      exam
      member.soft_delete!
      MsrMailer.finishing_exam(Exam.find(exam.id).user, exam, result: :passed).deliver_later
      perform_enqueued_jobs
      expect(delivered).to be_empty
    end

    it "tells staff the result of a trainee deleted before the job ran, marking the name" do
      deliver_after_deleting(member, MsrMailer.exam_results_staff(member, exam, result: :passed))
      expect(recipients).to eq([fixture[:trainer].email])
      expect(delivered.first.subject).to include("Pat (deleted account)")
      expect(html_of(delivered.first)).to include("Pat Deleted (deleted account)")
    end

    it "tells staff the result of a trainee deleted before the mail was queued" do
      exam
      member.soft_delete!
      MsrMailer.exam_results_staff(Exam.find(exam.id).user, Exam.find(exam.id), result: :passed).deliver_later
      perform_enqueued_jobs
      expect(recipients).to eq([fixture[:trainer].email])
      expect(delivered.first.subject).to include("(deleted account)")
    end

    it "names the trainee it is given" do
      other = create(:user, :regular_user, name: "Robin Given")
      MsrMailer.exam_results_staff(other, exam, result: :passed).deliver_now
      expect(delivered.first.subject).to include("Robin")
    end

    it "marks the trainee in the staff member's language" do
      fixture[:trainer].update!(locale: "fr")
      deliver_after_deleting(member, MsrMailer.exam_results_staff(member, exam, result: :passed))
      expect(delivered.first.subject).to include("Pat (compte supprimé)")
    end

    it "drops the exam results for a deleted staff member" do
      deliver_after_deleting(fixture[:trainer], MsrMailer.exam_results_staff(member, exam, result: :passed))
      expect(delivered).to be_empty
    end

    it "drops send_results_pp for a customer deleted before it was built" do
      order_item
      member.soft_delete!
      item = OrderItem.find(order_item.id)
      MsrMailer.send_results_pp(item, item.order.user, "Passed").deliver_now
      expect(delivered).to be_empty
    end

    it "drops send_user_pp_evaluation for a deleted account" do
      deliver_after_deleting(member, MsrMailer.send_user_pp_evaluation(create(:proficient_project), member))
      expect(delivered).to be_empty
    end

    it "drops send_kit_email for a deleted account" do
      deliver_after_deleting(member, MsrMailer.send_kit_email(member, create(:proficient_project).id))
      expect(delivered).to be_empty
    end
  end

  describe "volunteer mails" do
    let(:task) { create(:volunteer_task, title: "booth duty") }

    def staff_notice = MsrMailer.send_notification_to_staff_for_joining_task(task.id, member.id, staff.id)

    def volunteer_notice = MsrMailer.send_notification_to_volunteer_for_joining_task(task.id, member.id, staff.id)

    it "tells staff that a volunteer deleted since joined, marking the name" do
      deliver_after_deleting(member, staff_notice)
      expect(recipients).to eq([staff.email])
      expect(html_of(delivered.first)).to include("Pat Deleted (deleted account)")
    end

    it "drops the join notice for a deleted staff member" do
      deliver_after_deleting(staff, staff_notice)
      expect(delivered).to be_empty
    end

    it "drops the join confirmation for a deleted volunteer" do
      deliver_after_deleting(member, volunteer_notice)
      expect(delivered).to be_empty
    end

    it "gives a volunteer the address of their live staff contact" do
      volunteer_notice.deliver_now
      expect(html_of(delivered.first)).to include(staff.email)
    end

    it "gives the team address to a volunteer whose staff contact was deleted" do
      former = staff.email
      deliver_after_deleting(staff, volunteer_notice)
      expect(recipients).to eq([member.email])
      expect(html_of(delivered.first)).to include("volunteer@makerepo.com")
      expect(html_of(delivered.first)).not_to include(former)
    end

    it "drops the task request mail for a deleted volunteer" do
      deliver_after_deleting(member, MsrMailer.send_notification_for_task_request(task.id, member.id))
      expect(delivered).to be_empty
    end

    it "drops the request update for a deleted volunteer" do
      request = create(:volunteer_task_request, user: member, volunteer_task: task)
      deliver_after_deleting(member, MsrMailer.send_notification_for_task_request_update(request.id))
      expect(delivered).to be_empty
    end

    it "reports a printer issue of a reporter deleted since, marking the name" do
      issue = create(:printer_issue, reporter: member)
      deliver_after_deleting(member, MsrMailer.new_printer_issue(issue, staff.email))
      expect(recipients).to eq([staff.email])
      expect(html_of(delivered.first)).to include("Pat Deleted (deleted account)")
    end
  end

  describe "lists of addresses and order chat",
           mutant_expression: ["ApplicationMailer#mail", "ApplicationMailer#without_deleted_accounts",
                               "ApplicationMailer#deleted_account_address?"] do
    let(:approval) do
      UserBookingApproval.create!(user: member, identity: "GNG", approved: false, comments: "please",
                                  date: Date.new(2027, 1, 1))
    end

    it "leaves a deleted admin out of the approval request" do
      other = create(:user, :admin)
      addresses = [staff.email, other.email]
      deliver_after_deleting(staff, BookingMailer.send_booking_approval_request_sent(approval.id, addresses))
      expect(recipients).to eq([other.email])
    end

    it "sends no approval request when every address is a deleted account's" do
      deliver_after_deleting(staff, BookingMailer.send_booking_approval_request_sent(approval.id, [staff.email]))
      expect(delivered).to be_empty
    end

    it "drops a chat notification for a recipient deleted since" do
      chat_message = ChatMessage.create!(job_order: create(:job_order), sender: staff, message: "Hello")
      clear_enqueued_jobs
      deliver_after_deleting(member, ChatMessageMailer.new_message(chat_message, member.email))
      expect(delivered).to be_empty
    end

    it "still writes to a team mailbox that a deleted account also uses" do
      account = create(:user, :regular_user, email: "makerspace@uottawa.ca")
      account.soft_delete!
      JobOrderMailer.send_job_submitted(create(:job_order).id).deliver_now
      expect(recipients).to eq(["makerspace@uottawa.ca"])
    end
  end

  describe "job order mails" do
    let(:customer) { create(:user, :regular_user, name: "Pat Deleted") }
    let(:order) do
      seed_job_order_message!
      make_job_order!(owner: customer, status_key: :user_approval)
    end

    before { order.job_tasks.create!(title: "Task #1") }

    it "sends no customer mail for an order that never named an account" do
      order.update_columns(user_id: nil)
      JobOrderMailer.send_job_declined(order.id).deliver_now
      expect(delivered).to be_empty
    end

    {
      send_job_quote: ->(id) { JobOrderMailer.send_job_quote(id) },
      send_job_declined: ->(id) { JobOrderMailer.send_job_declined(id) },
      send_job_decision_confirmation: ->(id) { JobOrderMailer.send_job_decision_confirmation(id, true) },
      send_job_completed: ->(id) { JobOrderMailer.send_job_completed(id, "Ready") },
      payment_succeeded: ->(id) { JobOrderMailer.payment_succeeded(id) }
    }.each do |name, build|
      it "sends #{name} to a live customer" do
        build.call(order.id).deliver_later
        perform_enqueued_jobs
        expect(delivered.map { |mail| [mail.to, mail.bcc] }).to eq([[[customer.email], ["uottawa.makerepo@gmail.com"]]])
      end

      it "drops #{name} for a customer deleted since it was queued" do
        deliver_after_deleting(customer, build.call(order.id))
        expect(delivered).to be_empty
      end
    end

    it "tells a staff member about their assignment, marking a deleted customer's name" do
      deliver_after_deleting(customer, JobOrderMailer.staff_assigned(order.id, staff.id))
      expect(recipients).to eq([staff.email])
      expect(html_of(delivered.first)).to include("Pat Deleted (compte supprimé)", "Pat Deleted (deleted account)")
    end

    it "names a live customer unmarked in both languages of the assignment mail" do
      JobOrderMailer.staff_assigned(order.id, staff.id).deliver_now
      html = html_of(delivered.first)
      expect(html.scan("Pat Deleted").size).to eq(2)
      expect(html).not_to include("(deleted account)", "(compte supprimé)")
    end

    it "tells a staff member about an order that never named an account" do
      order.update_columns(user_id: nil)
      JobOrderMailer.staff_assigned(order.id, staff.id).deliver_now
      expect(recipients).to eq([staff.email])
      expect(html_of(delivered.first)).to include("Utilisateur supprimé", "Deleted user")
    end

    it "drops the assignment mail for a staff member deleted since" do
      deliver_after_deleting(staff, JobOrderMailer.staff_assigned(order.id, staff.id))
      expect(delivered).to be_empty
    end
  end
end
