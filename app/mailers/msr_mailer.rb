# frozen_string_literal: true

class MsrMailer < ApplicationMailer
  # The report workbooks mailed on a schedule: attachment name and the generator that builds it.
  REPORT_BUILDERS = {
    "NewMakerRepoUsers.xlsx" => :generate_new_users_report,
    "Visitors.xlsx" => :generate_visitors_report,
    "TrainingAttendees.xlsx" => :generate_training_attendees_report
  }.freeze

  # The +link+ of the mails below is a MailedLink request: the token is made here, when the mail is built.
  def confirmation_email(user, link)
    @user = user
    @hash = link_token(link)
    return skip_dead_link("confirmation_email", "user #{user.id}") unless @hash

    mail(to: @user.email)
  end

  # Sent to an address that already has an account when someone tries to sign up with it.
  # French first, then English. Nothing is sent when no account has the address any more.
  def sign_up_attempt_email(email)
    @user = User.holding_email(email).first
    return if @user.nil?

    @subject = "MakerRepo - #{I18n.t('msr_mailer.sign_up_attempt.subject', locale: :fr)} // #{I18n.t('msr_mailer.sign_up_attempt.subject', locale: :en)}"
    mail(to: @user.email, subject: @subject)
  end

  # Sent to an address that already has an account when a member asks to change theirs to it. It names no one.
  # Nothing is sent when no account has the address any more.
  def email_change_attempt_email(email)
    return unless User.holding_email(email).exists?

    mail(to: email)
  end

  def email_confirmation_email(new_email, user, link)
    @new_email = new_email
    @user = user
    @token = link_token(link)
    return skip_dead_link("email_confirmation_email", "user #{user.id}") unless @token

    mail(to: new_email, locale: user.locale, for_account: false)
  end

  def email_changed_email(user, old_email)
    return if user.deleted?

    @user = user
    mail(to: old_email, locale: user.locale, for_account: false)
  end

  # Tells a member that an admin changed their username, with the old and the new one and a link to the profile.
  def username_changed_email(user, old_username)
    @user = user
    @old_username = old_username
    mail(to: @user.email)
  end

  def confirm_password_change(user)
    @user = user
    mail(to: @user.email)
  end

  def welcome_email(user)
    @user = user
    @url = "http://makerepo.com/login"
    mail(to: @user.email)
  end

  def send_profile_update(bcc_emails)
    mail(
      to: "uottawa.makerepo@gmail.com",
      subject: "CEED - Action Needed - Please update your profile information",
      bcc: bcc_emails
    )
  end

  def send_cc_money_email(email, cc, link)
    @cc = cc
    @hash = link_token(link)
    return skip_dead_link("send_cc_money_email", "cc_money #{link[:record].id}") unless @hash

    mail(to: email, for_account: false) # subject from msr_mailer.send_cc_money_email.subject, in the recipient's language
  end

  def send_kit_email(user, pp)
    @user = user
    @pp = pp
    mail(to: @user.email)
  end

  def send_admin_pp_evaluation(pp)
    @pp = pp
    email =
      if @pp.training.skill.name.downcase == "technical"
        "makerspace@uottawa.ca"
      else
        "mtc@uottawa.ca"
      end
    mail(to: email, subject: "A new proficient project needs to be evaluated")
  end

  def send_user_pp_evaluation(pp, user)
    @pp = pp
    @user = user
    @email =
      if @pp.training.skill.name.downcase == "technical"
        "makerspace@uottawa.ca"
      else
        "mtc@uottawa.ca"
      end
    mail(to: @user.email)
  end

  def send_results_pp(oi, user, result)
    @result = result
    @pp = oi.proficient_project
    @oi = oi
    @user = user
    mail(to: @user&.email)
  end

  def repo_report(repository, user)
    @repository = repository
    @user = user
    mail(
      reply_to: user.email,
      to: "uottawa.makerepo@gmail.com",
      subject: "Repository #{repository.title} reported"
    )
  end

  # Mail can wait in the queue or be retried for hours, so the link is checked when the mail is built: one
  # whose link no longer applies is not sent (the person asks again).
  def forgot_password(email, link)
    @token = link_token(link) { User.password_reset_link_valid?(link) }
    return skip_dead_link("forgot_password", "user #{reset_user_id(email, link).inspect}") unless @token

    mail(to: email)
  end

  def send_training_report(to)
    attach_reports(1.week.ago.beginning_of_week, 1.week.ago.end_of_week, ["TrainingAttendees.xlsx"])

    mail(to: "makerspace@uottawa.ca", subject: "Training Reports", bcc: to)
  end

  # @param [Array<String>] to
  def send_monthly_report(to)
    attach_reports(1.month.ago.beginning_of_month, 1.month.ago.end_of_month)

    mail(to: "makerspace@uottawa.ca", subject: "Monthly Reports", bcc: to)
  end

  # @param [Array<String>] to
  def send_weekly_report(to)
    attach_reports(1.week.ago.beginning_of_week, 1.week.ago.end_of_week)

    mail(to: "makerspace@uottawa.ca", subject: "Weekly Reports", bcc: to)
  end

  # Sends a raw csv dump to someone
  # 'someone' should have a script running that grabs this email
  # and passes the attachments to CDEL
  # Power Automate grabs and sends to a folder on the CEED sharepoint
  #
  # month: the first day of the month to report on; last month when omitted.
  def send_cdel_monthly_report(to, month: nil)
    start_date = month ? month.in_time_zone.beginning_of_month : 1.month.ago.beginning_of_month
    end_date = start_date.end_of_month

    # List of {data: csv, filename: string}
    # Look into CdelReportGenerator for details
    CdelReportGenerator
      .generate_all_reports(start_date, end_date)
      .each do |report|
        attachments[report[:filename]] = {
          mime_type: "text/csv",
          content: report[:data]
        }
      end

    mail(
      to: to,
      for_account: false,
      subject: "CDEL Reports from #{start_date.to_date} to #{end_date.to_date}",
      body: ""
    )
  end

  # This is sent by staff when a printer fails and it has someone
  # assigned to it, so they come back and restart it instead of waiting
  # 7 hours to receive a pile of plastic
  def print_failed(printer, user, notes)
    @message =
      sanitize(JobOrderMessage
        .print_failed
        .format_print_failed(printer, user, notes))
    mail(
      to: user.email,
      reply_to: "makerspace@uottawa.ca",
      bcc: "uottawa.makerepo@gmail.com",
      subject: subject_for(user.email, printer: printer.number)
    )
  end

  # A signed-in user's copy of their help request, in their language. The team gets its own copy
  # from issue_email_copy_to_team, called with the same arguments.
  # contact_email: the address the reporter typed, shown to the team when they chose to share it
  # (the mail itself always goes to +email+). account: the signed-in user, always shown to the
  # team because the typed name and contact details are not verified.
  def issue_email(name, email, subject, comments, share_email, app_version = nil, contact_email: nil, account: nil,
                  type_of_request: nil)
    assign_issue(name, email, subject, comments, share_email, app_version, contact_email:, account:, type_of_request:)
    mail(to: @email, subject: subject_for(@email, subject: @subject))
  end

  # The team's copy of a signed-in user's help request: the same mail as issue_email, in English.
  def issue_email_copy_to_team(name, email, subject, comments, share_email, app_version = nil, contact_email: nil,
                               account: nil, type_of_request: nil)
    assign_issue(name, email, subject, comments, share_email, app_version, contact_email:, account:, type_of_request:)
    mail(to: "uottawa.makerepo@gmail.com", locale: :en, for_account: false, template_name: "issue_email",
         subject: I18n.t("msr_mailer.issue_email.subject", locale: :en, subject: @subject))
  end

  # Anonymous /api/v1 support requests: goes to the team only. The reporter's (unverified)
  # address is in Reply-To and the body, never To/Cc/Bcc, so this cannot relay mail to third parties.
  def issue_email_to_team(name, email, subject, comments, app_version = nil, via: 'the MakerRepo app',
                          type_of_request: nil)
    @type_of_request = type_of_request
    @name = name
    @email = email
    @via = via
    @subject = subject
    @comments = comments
    @app_version = app_version

    mail(
      to: "uottawa.makerepo@gmail.com",
      reply_to: @email,
      subject: "Issue Report | #{@subject}"
    )
  end

  def send_exam(user, training_session)
    @user = user
    @training_session = training_session
    email = @user.email
    mail(to: email)
  end

  # result: what Exam#grade! returned for the exam (by default its status). A fail with no retake
  # (:failed_no_attempts_left, :failed_no_questions) says why instead of offering one more try.
  def finishing_exam(user, exam, result: exam.status.to_sym)
    @user = user
    @exam = exam
    @result = result
    @training_session = exam.training_session
    email = @user&.email
    mail(to: email)
  end

  # result: as for #finishing_exam. A fail with no retake says why (attempts used up, or no questions to
  # draw a retake from: add some) instead of saying nothing more is needed.
  def exam_results_staff(user, exam, result: exam.status.to_sym)
    @user = user || exam.display_user
    @exam = exam
    @result = result
    @training_session = exam.training_session
    @staff = @training_session.user
    email = @staff.email
    mail(
      to: email,
      subject: subject_for(email, name: DisplayUser.marked(@user.name.split.first.capitalize,
                                                           deleted: @user.deleted?, locale: recipient_locale(email)))
    )
  end

  def send_new_project_proposals
    email = "makerlab@uottawa.ca"
    mail(to: email, subject: "New Project Proposal")
  end

  def send_notification_to_staff_for_joining_task(
    volunteer_task_id,
    volunteer_id,
    staff_id
  )
    @volunteer_task = VolunteerTask.find(volunteer_task_id)
    @volunteer = User.unscoped.find(volunteer_id)
    email_staff = staff_id ? User.unscoped.find(staff_id).email : "volunteer@makerepo.com"
    mail(
      to: email_staff,
      subject: subject_for(email_staff, task: @volunteer_task.localized_title(recipient_locale(email_staff)).capitalize)
    )
  end

  def send_notification_to_volunteer_for_joining_task(
    volunteer_task_id,
    volunteer_id,
    staff_id
  )
    staff = User.find_by(id: staff_id) if staff_id
    @email_staff = staff&.email || "volunteer@makerepo.com"
    @volunteer_task = VolunteerTask.find(volunteer_task_id)
    volunteer = User.unscoped.find(volunteer_id)
    email_volunteer = volunteer.email
    mail(
      to: email_volunteer,
      subject: subject_for(email_volunteer, task: @volunteer_task.localized_title(recipient_locale(email_volunteer)).capitalize)
    )
  end

  def send_notification_for_task_request(volunteer_task_id, volunteer_id)
    @email_staff = "volunteer@makerepo.com"
    @volunteer_task = VolunteerTask.find(volunteer_task_id)
    volunteer = User.unscoped.find(volunteer_id)
    email_volunteer = volunteer.email
    mail(
      to: email_volunteer,
      subject: subject_for(email_volunteer, task: @volunteer_task.localized_title(recipient_locale(email_volunteer)).capitalize),
      bcc: @email_staff
    )
  end

  def send_notification_for_task_request_update(volunteer_task_request_id)
    @email_staff = "volunteer@makerepo.com"
    volunteer_task_request =
      VolunteerTaskRequest.find(volunteer_task_request_id)
    @volunteer_task = volunteer_task_request.volunteer_task
    email_volunteer = volunteer_task_request.user&.email
    mail(
      to: email_volunteer,
      subject: subject_for(email_volunteer, task: @volunteer_task.localized_title(recipient_locale(email_volunteer)).capitalize)
    )
  end

  def unlock_account(user, link)
    @user_hash = link_token(link) { User.unlock_link_valid?(link) }
    return skip_dead_link("unlock_account", "user #{user.id}") unless @user_hash

    @user = user
    mail(to: @user.email)
  end

  def new_printer_issue(issue, recipient_email)
    @issue = issue
    mail(to: recipient_email, subject: "New Printer Issue: #{issue.summary}")
  end

  private

  # Attaches the named report workbooks (all of them by default) for the period.
  def attach_reports(start_date, end_date, filenames = REPORT_BUILDERS.keys)
    filenames.each do |filename|
      package = ReportGenerator.public_send(REPORT_BUILDERS.fetch(filename), start_date, end_date)
      attachments[filename] = SpreadsheetFile.new(package, filename).attachment
    end
  end

  def assign_issue(name, email, subject, comments, share_email, app_version, contact_email:, account:,
                   type_of_request:)
    @type_of_request = type_of_request
    @account = account
    @name = name
    @email = email
    @contact_email = contact_email.presence || email
    @subject = subject
    @comments = comments
    @share_email = share_email
    @app_version = app_version
  end

  # The token for a MailedLink request, nil when the link no longer applies.
  # A mail queued before mails were given requests holds a ready token, a String. The block says whether it still
  # works; without one it is sent. Once no such mail is left in the queue, remove this branch, the blocks and
  # reset_user_id's lookup by address.
  def link_token(link)
    return MailedLink.token(link) unless link.is_a?(String)

    link if !block_given? || yield
  end

  def reset_user_id(email, link)
    link.is_a?(String) ? User.find_by(email: email)&.id : link[:record].id
  end

  # Building no mail makes Action Mailer deliver nothing. The token itself is never logged.
  def skip_dead_link(mail_name, record)
    Rails.logger.info("MsrMailer##{mail_name} not sent: its link no longer applies (#{record})")
  end
end
