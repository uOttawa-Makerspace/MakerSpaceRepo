# frozen_string_literal: true

require "rails_helper"

RSpec.describe IntegrationHealth::MailDelivery, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  # The queue tables are built in the example's transaction (see spec/jobs/failed_job_cleanup_job_spec.rb).
  before do
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    travel_to(Time.zone.parse("2026-11-18 12:00"))
  end

  def check(delivery_method: :smtp, smtp: { address: "smtp.example.com" }, staging: false, redirect_address: nil)
    described_class.new(delivery_method:, smtp:, staging:, redirect_address:)
  end

  def delivery_job(finished_at: nil, failed: false, class_name: "ApplicationMailDeliveryJob")
    id = SolidQueue::Job.insert_all!([{ class_name:, queue_name: "default", arguments: "{}", finished_at: }])
                        .first["id"]
    SolidQueue::FailedExecution.create!(job_id: id, error: { exception_class: "Net::SMTPFatalError" }) if failed
  end

  it "is not configured when mail goes by SMTP without SMTP credentials" do
    expect(check(smtp: nil).status).to eq(IntegrationHealth.off(:smtp_missing))
  end

  it "fails in staging without a redirect address, since staging then sends nothing" do
    expect(check(staging: true).status).to eq(IntegrationHealth.failing(:staging_held))
  end

  it "needs a look while a delivery job has failed" do
    delivery_job(failed: true)

    expect(check.status).to eq(IntegrationHealth.warning(:failed_mail))
  end

  it "works when mail is sent, in staging to the redirect inbox" do
    delivery_job(finished_at: 1.hour.ago)

    expect(check.status).to eq(IntegrationHealth.ok(:sending))
    expect(check(staging: true, redirect_address: "inbox@example.com").status)
      .to eq(IntegrationHealth.ok(:staging_redirected))
  end

  it "does not ask for SMTP credentials when mail is not delivered by SMTP" do
    expect(check(delivery_method: :letter_opener_web, smtp: nil).status).to eq(IntegrationHealth.ok(:sending))
    expect(check(delivery_method: :letter_opener_web, smtp: nil).facts.keys)
      .to eq(%i[delivery_method last_sent failed_mail])
  end

  it "reads the settings as set or missing, the last mail sent and the failed mail, never the address" do
    delivery_job(finished_at: 2.hours.ago)
    delivery_job(finished_at: 1.hour.ago, class_name: "ActionMailer::MailDeliveryJob")
    delivery_job(failed: true)
    SolidQueue::Job.insert_all!([{ class_name: "CardTapJob", queue_name: "default", arguments: "{}",
                                   finished_at: Time.current }])

    expect(check(staging: true, redirect_address: "inbox@example.com").facts)
      .to eq(delivery_method: "smtp", smtp_credentials: true, staging_redirect: true, last_sent: 1.hour.ago,
             failed_mail: 1)
  end
end
