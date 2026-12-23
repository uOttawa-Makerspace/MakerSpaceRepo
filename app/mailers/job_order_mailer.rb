class JobOrderMailer < ApplicationMailer
  # What the quote mail reads for each task, loaded with the order.
  QUOTE_MAIL_TASK_ASSOCIATIONS = [
    { job_service: :job_service_group },
    { job_task_quote: :job_task_quote_options },
    { job_task_options: :job_option }
  ].freeze

  helper_method :customer_name

  # The mails to the customer and to an assigned staff member are written in the recipient's saved language, and the
  # mails to the makerspace team mailbox in English (see ApplicationMailer#mail);
  # the quote, the decision confirmation and the staff assignment carry a French and an English half for everyone.
  # Subjects come from job_order_mailer.<action>.
  def send_job_submitted(job_order_id)
    return unless find_order(job_order_id)

    staff_mail("makerspace@uottawa.ca")
  end

  # an order went back to "Waiting for Staff Approval" because its quote no longer describes it
  # (JobOrder#apply_owner_change!, JobOrder#checkout_link). Same recipient and expedited handling as send_job_submitted.
  def send_job_requote_needed(job_order_id, reason)
    return unless find_order(job_order_id)
    @reason = reason

    staff_mail("makerspace@uottawa.ca", id: @job_order.id)
  end

  # user_comments: the note staff wrote for the customer with the quote, shown in the mail when present.
  def send_job_quote(job_order_id, reminder = false, user_comments = nil)
    # Asked before the tasks are loaded, so that nothing is read for a mail that will not be built.
    return unless find_order(job_order_id) && without_deleted_accounts(customer_address).any?

    ActiveRecord::Associations::Preloader.new(records: [@job_order],
                                              associations: { job_tasks: QUOTE_MAIL_TASK_ASSOCIATIONS }).call
    @user_comments = user_comments.presence

    @reminder = reminder
    @hash = @job_order.approval_token

    approved_before = @job_order.job_order_statuses.where(job_status: JobStatus.user_approval).count > 1
    customer_mail(bilingual_subject(approved_before ? "subject_reapproved" : "subject_approved", id: @job_order.id))
  end

  def send_job_declined(job_order_id)
    return unless find_order(job_order_id)

    customer_mail(subject_for(customer_address, id: @job_order.id))
  end

  def send_job_user_approval(job_order_id)
    return unless find_order(job_order_id)

    staff_mail("makerspace@uottawa.ca")
  end

  def send_job_user_declined(job_order_id)
    return unless find_order(job_order_id)

    staff_mail("makerspace@uottawa.ca")
  end

  # Tells the customer their own approval or decline of the quote was recorded.
  def send_job_decision_confirmation(job_order_id, approved)
    return unless find_order(job_order_id)
    @approved = approved

    customer_mail(bilingual_subject(approved ? "subject_approved" : "subject_declined", id: @job_order.id))
  end

  def send_job_completed(job_order_id, message)
    return unless find_order(job_order_id)

    @message =
      if message.present?
        sanitize(message)
      else
        sanitize(JobOrderMessage
          .find_by(name: "processed")
          .retrieve_message(@job_order.id))
      end

    customer_mail(subject_for(customer_address, id: @job_order.id))
  end

  def payment_succeeded(job_order_id, message = nil)
    return unless find_order(job_order_id)
    @message = sanitize(message) if message.present?

    customer_mail(subject_for(customer_address, id: @job_order.id))
  end

  def staff_assigned(job_order_id, staff_member_id)
    return unless find_order(job_order_id)

    @staff_member = User.unscoped.find(staff_member_id)
    staff_mail(@staff_member.email, id: @job_order.id)
  end

  private

  def find_order(job_order_id)
    @job_order = JobOrder.find_by(id: job_order_id)
  end

  # Read through display_user so that ApplicationMailer#mail, not each mail, drops a deleted account's.
  def customer_address = @job_order.display_user&.email

  # The customer as staff read them; an order may never have named an account.
  def customer_name(locale)
    customer = @job_order.display_user
    return t("users.deleted_user", locale:) unless customer

    DisplayUser.marked(customer.name, deleted: customer.deleted?, locale:)
  end

  def customer_mail(subject)
    mail(to: customer_address, reply_to: "makerspace@uottawa.ca", bcc: "uottawa.makerepo@gmail.com", subject:)
  end

  # An expedited order is flagged in the subject and sent with high priority.
  def staff_mail(address, **values)
    subject = subject_for(address, **values)
    return mail(to: address, subject:) unless @job_order.expedited?

    subject = I18n.t("job_order_mailer.expedited_subject", subject:, locale: recipient_locale(address))
    mail(to: address, subject:, Importance: "high", "X-Priority": "1")
  end
end
