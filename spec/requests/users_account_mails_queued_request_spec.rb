# frozen_string_literal: true

require "rails_helper"

# The mail that follows a committed account change (confirmation, email change, password change and reset)
# is queued after the write, so a mail that cannot be sent never turns a change that happened into an
# error page, and a used token stays used.
RSpec.describe "Account change mails are queued after the write",
  type: :request,
  mutant_expression: "UsersController*" do
  let(:password) { "asa32A353#" }
  let(:new_pw) { "Brand-new-pw-7731!" }
  let(:expired_alert) { "This link has expired or has already been used. Please request a new one." }

  # A delivery method that always fails, standing for an unreachable mail server. The mailer class method
  # is not stubbed: the controller only builds the mail, and the failure belongs to the sending.
  let(:failing_delivery) do
    Class.new do
      def initialize(settings)
        @settings = settings
      end

      def deliver!(_mail)
        raise Net::SMTPFatalError, "550 mail refused"
      end
    end
  end
  let(:deliveries) { ActionMailer::Base.deliveries }

  before do
    block_external_http!
    ActionMailer::Base.add_delivery_method :always_failing, failing_delivery
  end

  def login!(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
    user
  end

  def with_failing_mail_server
    previous = MsrMailer.delivery_method
    MsrMailer.delivery_method = :always_failing
    yield
  ensure
    MsrMailer.delivery_method = previous
  end

  def queued_mail_jobs
    ActiveJob::Base.queue_adapter.enqueued_jobs.select { |job| job["job_class"] == "ApplicationMailDeliveryJob" }
  end

  describe "POST /confirm" do
    let(:user) { create(:user, :regular_user_not_confirmed) }

    it "delivers the welcome email once the queued job runs" do
      token = user.generate_token_for(:email_confirmation)
      post confirm_users_path, params: { token: token }
      expect(deliveries).to be_empty
      perform_enqueued_jobs
      expect(deliveries.map(&:to)).to eq([[user.email]])
      expect(deliveries.first.subject).to eq("Welcome to MakerRepo")
    end

    it "keeps the confirmation and shows the success notice when the mail cannot be sent" do
      token = user.generate_token_for(:email_confirmation)
      with_failing_mail_server { post confirm_users_path, params: { token: token } }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to start_with("The email has been confirmed")
      expect(user.reload.confirmed).to be(true)
      expect(queued_mail_jobs.size).to eq(1)
    end

    it "refuses the token the second time and queues no second mail" do
      token = user.generate_token_for(:email_confirmation)
      2.times { post confirm_users_path, params: { token: token } }
      expect(flash[:alert]).to eq(expired_alert)
      expect(queued_mail_jobs.size).to eq(1)
    end
  end

  describe "POST /confirm_edited_email" do
    let(:user) { login!(create(:user, :regular_user)) }

    it "delivers the notice to the old address once the queued job runs" do
      old_email = user.email
      post confirm_edited_email_users_path, params: { token: user.generate_email_change_token("bob@bob.ca") }
      expect(deliveries).to be_empty
      perform_enqueued_jobs
      expect(deliveries.map(&:to)).to eq([[old_email]])
      expect(deliveries.first.subject).to be_present
    end

    it "keeps the new address and shows the success notice when the mail cannot be sent" do
      token = user.generate_email_change_token("bob@bob.ca")
      with_failing_mail_server { post confirm_edited_email_users_path, params: { token: token } }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("The email has been updated to bob@bob.ca !")
      expect(user.reload.email).to eq("bob@bob.ca")
      expect(queued_mail_jobs.size).to eq(1)
    end

    it "refuses the token the second time and queues no second mail" do
      token = user.generate_email_change_token("bob@bob.ca")
      2.times { post confirm_edited_email_users_path, params: { token: token } }
      expect(user.reload.email).to eq("bob@bob.ca")
      expect(queued_mail_jobs.size).to eq(1)
    end
  end

  describe "POST /change_email" do
    let(:user) { login!(create(:user, :regular_user)) }

    before { user }
    let(:params) do
      { new_email: "bob@bob.ca", confirm_new_email: "bob@bob.ca", current_password: password }
    end

    it "delivers the confirmation to the new address once the queued job runs" do
      post change_email_users_path, params: params
      expect(deliveries).to be_empty
      perform_enqueued_jobs
      expect(deliveries.map(&:to)).to eq([["bob@bob.ca"]])
      expect(deliveries.first.subject).to eq("Makerepo | Please confirm your new email")
    end

    it "shows the success notice and queues the mail when the mail cannot be sent" do
      with_failing_mail_server { post change_email_users_path, params: params }
      expect(response).to redirect_to(settings_admin_path)
      expect(flash[:notice]).to eq("A confirmation email has been sent to the new email")
      expect(user.reload.email).not_to eq("bob@bob.ca")
      expect(queued_mail_jobs.size).to eq(1)
    end
  end

  describe "PATCH change_password" do
    let(:user) { login!(create(:user, :regular_user)) }

    def change_password!
      patch change_password_user_path(user.username),
        params: { user: { old_password: password, password: new_pw, password_confirmation: new_pw } }
    end

    it "delivers the confirmation once the queued job runs" do
      change_password!
      expect(deliveries).to be_empty
      perform_enqueued_jobs
      expect(deliveries.map(&:to)).to eq([[user.email]])
    end

    it "keeps the new password, the session and the success notice when the mail cannot be sent" do
      with_failing_mail_server { change_password! }
      expect(response).to redirect_to(settings_admin_path)
      expect(flash[:notice]).to match(/Password changed successfully/)
      expect(user.reload.pword).to eq(new_pw)
      expect(session[:token_version]).to eq(user.token_version)
      expect(queued_mail_jobs.size).to eq(1)
    end
  end

  describe "PATCH reset_password_confirmation" do
    let(:user) { create(:user, :regular_user) }

    def reset!(token)
      patch reset_password_confirmation_users_path,
        params: { token: token, password: new_pw, password_confirmation: new_pw }
    end

    it "delivers the confirmation once the queued job runs" do
      reset!(user.generate_token_for(:password_reset))
      expect(deliveries).to be_empty
      perform_enqueued_jobs
      expect(deliveries.map(&:to)).to eq([[user.email]])
    end

    it "keeps the new password and shows the success notice when the mail cannot be sent" do
      token = user.generate_token_for(:password_reset)
      with_failing_mail_server { reset!(token) }
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to start_with("Your password has been updated")
      expect(user.reload.pword).to eq(new_pw)
      expect(queued_mail_jobs.size).to eq(1)
    end

    it "refuses the token the second time and queues no second mail" do
      token = user.generate_token_for(:password_reset)
      2.times { reset!(token) }
      expect(flash[:alert]).to be_present
      expect(queued_mail_jobs.size).to eq(1)
    end
  end
end
