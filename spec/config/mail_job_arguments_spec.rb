# frozen_string_literal: true

require "rails_helper"

# A queued mail is given records and plain values: the token of a personal link is made when the mail is built, so
# that no job argument holds one (spec/support/mail_job_tokens.rb checks that for every mail any example queues).
# Every mail action is listed here with the arguments its callers give it, and the
# mails with a personal link are queued through the actions that send them. A new mail action fails this spec until
# it is added with its caller's arguments.
RSpec.describe "The arguments of queued mails", type: :request do
  include JobOrderSpecHelpers
  include ShopOrderApplierSpecHelpers

  before { block_external_http! }

  def queued_mail_arguments
    enqueued_jobs.select { |job| job["job_class"] == ApplicationMailDeliveryJob.name }.map { |job| job["arguments"] }
  end

  def expect_no_token_queued
    expect(queued_mail_arguments).not_to be_empty
    expect(MailJobTokens.in(queued_mail_arguments)).to eq([])
  end

  let(:user) { create(:user, :regular_user) }
  let(:row) { create(:cc_money, user: nil, linked: false, purchaser_email: "buyer@example.test") }

  describe "what counts as a token" do
    it "includes every kind of token the app mails or signs" do
      seed_job_statuses!
      job_order = make_job_order!(owner: user, status_key: :user_approval)
      tokens = [
        user.generate_token_for(:password_reset), user.generate_token_for(:account_unlock),
        user.generate_token_for(:email_confirmation), user.generate_email_change_token("new@example.test"),
        row.claim_token, job_order.approval_token, job_order.pay_token, user.token, user.to_sgid.to_s,
        "https://makerepo.com/confirm?token=abc"
      ]

      expect(tokens.reject { |token| MailJobTokens.token?(token) }).to eq([])
    end
  end

  describe "a mail with a personal link" do
    it "is queued without one for a password reset" do
      user.send_password_reset

      expect_no_token_queued
    end

    it "is queued without one for an account unlock" do
      user.lock_account!

      expect_no_token_queued
    end

    it "is queued without one at sign-up" do
      attributes = FactoryBot.attributes_for(:user, :regular_user, password: "asa32A353#", name: "Pat Member")
      post users_path, params: { user: attributes }

      expect_no_token_queued
    end

    it "is queued without one when a confirmation is asked for again" do
      unconfirmed = create(:user, :regular_user_not_confirmed)
      post resend_confirmation_users_path, params: { user: { email: unconfirmed.email } }

      expect_no_token_queued
    end

    it "is queued without one for a change of email" do
      post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
      post change_email_users_path,
           params: { new_email: "new@example.test", confirm_new_email: "new@example.test",
                     current_password: "asa32A353#" }

      expect_no_token_queued
    end

    it "is queued without one for a CC Money claim sent by an admin" do
      admin = create(:user, :admin)
      post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
      post admin_cc_money_claim_email_path(row), params: { email: "buyer@example.test" }
      patch admin_cc_money_purchase_email_path(row), params: { email: "right@example.test" }

      expect(queued_mail_arguments.size).to eq(2)
      expect_no_token_queued
    end

    it "is queued without one for the CC Money claim of a paid order" do
      apply_order({ id: 7201, customer: { email: "buyer@example.test" },
                    line_items: [{ product_id: Payments::ShopifyAdapter::Order::CC_PRODUCT_ID, quantity: 1 }] })

      expect_no_token_queued
    end
  end

  # One queued mail of each action, with the kind of arguments its callers give.
  def samples
    {
      "BookingMailer" => {
        send_booking_needs_approval: [1], send_booking_automatically_approved: [1], send_booking_approved: [1],
        send_booking_updated: [1], send_booking_declined: [1], send_booking_approval_request_sent: [1, []],
        send_booking_approval_request_approved: [1], send_booking_access_denied: [1]
      },
      "ChatMessageMailer" => { new_message: [user, "someone@example.test"] },
      "JobOrderMailer" => {
        send_job_submitted: [1], send_job_requote_needed: [1, "owner_change"], send_job_quote: [1, false, "Note"],
        send_job_declined: [1], send_job_user_approval: [1], send_job_user_declined: [1],
        send_job_decision_confirmation: [1, true], send_job_completed: [1, "Note"], payment_succeeded: [1, "Note"],
        staff_assigned: [1, 2]
      },
      "KeyRequestMailer" => { send_key_request_denied: [1, "Reason"] },
      "LockerMailer" => %i[locker_requested payment_voided locker_assigned locker_checkout locker_cancelled
                           rental_expired locker_moved].index_with([]),
      "MsrMailer" => msr_samples
    }
  end

  def msr_samples = link_mail_samples.merge(account_mail_samples, other_mail_samples)

  def link_mail_samples
    {
      confirmation_email: [user, MailedLink.request(user, :email_confirmation)],
      email_confirmation_email: ["new@example.test", user, email_change_request("new@example.test")],
      forgot_password: [user.email, MailedLink.request(user, :password_reset)],
      unlock_account: [user, MailedLink.request(user, :account_unlock)],
      send_cc_money_email: [row.purchaser_email, 10, MailedLink.request(row, :cc_claim)]
    }
  end

  def email_change_request(address) = MailedLink.request(user, :email_change, new_email: address)

  def account_mail_samples
    {
      sign_up_attempt_email: [user.email], email_change_attempt_email: [user.email],
      email_changed_email: [user, "old@example.test"],
      username_changed_email: [user, "old-name"], confirm_password_change: [user], welcome_email: [user],
      send_profile_update: [["someone@example.test"]], send_kit_email: [user, 1], send_admin_pp_evaluation: [1],
      send_user_pp_evaluation: [1, user], send_results_pp: [1, user, "Passed"], repo_report: [user, user]
    }
  end

  def other_mail_samples
    {
      send_training_report: ["someone@example.test"], send_monthly_report: [["someone@example.test"]],
      send_weekly_report: [["someone@example.test"]], send_cdel_monthly_report: ["someone@example.test"],
      print_failed: [1, user, "Note"], issue_email: ["Name", "someone@example.test", "Subject", "Text", true],
      issue_email_copy_to_team: ["Name", "someone@example.test", "Subject", "Text", true],
      issue_email_to_team: ["Name", "someone@example.test", "Subject", "Text"], send_exam: [user, 1],
      finishing_exam: [user, 1], exam_results_staff: [user, 1], send_new_project_proposals: [],
      send_notification_to_staff_for_joining_task: [1, 2, 3],
      send_notification_to_volunteer_for_joining_task: [1, 2, 3], send_notification_for_task_request: [1, 2],
      send_notification_for_task_request_update: [1], new_printer_issue: [1, "someone@example.test"]
    }
  end

  def queue(mailer_name, action, args)
    mailer = mailer_name.constantize
    mailer = mailer.with(locker_rental: create(:locker_rental)) if mailer == LockerMailer
    mailer.public_send(action, *args).deliver_later
  end

  # The app's mailers, read from their files: a class a spec makes up stays among the descendants for a while.
  def app_mailers
    files = Rails.root.glob("app/mailers/*_mailer.rb")
    files.map { |file| file.basename(".rb").to_s.camelize.constantize } - [ApplicationMailer]
  end

  def every_mail_action
    app_mailers.flat_map do |mailer|
      # Its own public methods: action_methods also holds those of the helpers ApplicationMailer includes.
      mailer.public_instance_methods(false).map { |action| "#{mailer.name}##{action}" }
    end
  end

  it "lists every mail" do
    listed = samples.flat_map { |mailer, actions| actions.keys.map { |action| "#{mailer}##{action}" } }

    expect(listed).to match_array(every_mail_action)
  end

  it "holds no token for any mail" do
    samples.each { |mailer, actions| actions.each { |action, args| queue(mailer, action, args) } }

    expect(queued_mail_arguments.size).to eq(every_mail_action.size)
    expect_no_token_queued
  end
end
