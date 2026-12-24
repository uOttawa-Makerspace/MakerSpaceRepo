# frozen_string_literal: true

require "rails_helper"

# What Airbrake receives for an error reported through Rails.error: the notice is built, filtered and sent by the real
# sender, to a stubbed address.
RSpec.describe "The Airbrake notice of a reported error", type: :request do
  let(:user) { create(:user, :regular_user) }
  let(:notices) { [] }
  let(:notifier) { Airbrake::NoticeNotifier.new }
  let(:reporting_job) do
    stub_const("ReportingJob", Class.new(ApplicationJob) do
      def perform(member)
        Rails.error.report(RuntimeError.new("boom"), handled: true, context: { user_id: member.id })
      end
    end)
  end

  around do |example|
    config = Airbrake::Config.instance
    Airbrake::Config.instance = Airbrake::Config.new(project_id: 1, project_key: "key", performance_stats: false)
    example.run
  ensure
    Airbrake::Config.instance = config
  end

  before do
    stub_request(:post, %r{/api/v3/projects/1/notices}).to_return do |request|
      notices << JSON.parse(request.body)
      { status: 201, body: { id: "1" }.to_json }
    end
    allow(Airbrake).to receive(:configured?).and_return(true)
    allow(Airbrake).to receive(:notify) { |error, params, &block| notifier.notify(error, params, &block) }
  end

  # Waits for the notices still to be sent.
  def sent
    notifier.close
    notices
  end

  def change_password_with_a_failing_save
    allow_any_instance_of(User).to receive(:store_new_password!).and_raise(ActiveRecord::StatementInvalid, "boom")
    patch change_password_user_path(user.username),
          params: { user: { old_password: "asa32A353#", password: "Another4321#x",
                            password_confirmation: "Another4321#x" } }
  end

  it "names the controller and action of the request, and every handled error keeps its own answer" do
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }

    2.times do
      change_password_with_a_failing_save
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to start_with("Your new password could not be saved")
    end

    expect(sent.map { |notice| notice["params"].slice("controller", "action", "source", "handled") })
      .to eq([{ "controller" => "users", "action" => "change_password", "source" => "users#update_password",
                "handled" => true }] * 2)
  end

  it "names the job, without its arguments" do
    job = reporting_job.new(user)
    job.perform_now

    notice = sent.sole
    expect(notice["params"]).to include("job" => "ReportingJob", "job_id" => job.job_id, "user_id" => user.id)
    expect(notice.to_json).not_to include(user.email)
  end

  # Mailers handle the errors of their own jobs, so only the queue reports a mail that failed for good.
  it "names a failed mail job and its id, without its arguments" do
    allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(Net::SMTPFatalError, "refused")
    job = ApplicationMailDeliveryJob.new("MsrMailer", "welcome_email", "deliver_now", args: [user])

    expect { Rails.application.executor.wrap(source: "application.solid_queue") { job.perform_now } }
      .to raise_error(Net::SMTPFatalError)

    notice = sent.sole
    expect(notice["params"])
      .to include("job" => "ApplicationMailDeliveryJob", "job_id" => job.job_id, "handled" => false)
    expect(notice.to_json).not_to include(user.email)
  end
end
