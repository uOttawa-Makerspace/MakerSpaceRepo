# frozen_string_literal: true

require "rails_helper"

# Staging runs on a copy of production data, so its accounts belong to real people. Every mail staging sends goes to
# the one address in STAGING_MAIL_REDIRECT_TO instead, and nothing is sent when that is not set. Other environments
# deliver as addressed.
RSpec.describe StagingMailRedirect do
  let(:redirect_to) { "staging-inbox@example.com" }

  before do
    stub_const("StagingRedirectProbeMailer", Class.new(ApplicationMailer) do
      def note
        mail(to: "member@example.com", cc: "other@example.com", bcc: "hidden@example.com",
             reply_to: "asker@example.com", subject: "Your locker", body: "Hello")
      end
    end)
    ActionMailer::Base.deliveries.clear
  end

  def in_environment(name, redirect: nil)
    allow(Rails).to receive(:env).and_return(ActiveSupport::EnvironmentInquirer.new(name))
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("STAGING_MAIL_REDIRECT_TO").and_return(redirect)
  end

  def deliver
    StagingRedirectProbeMailer.note.deliver_now
    ActionMailer::Base.deliveries
  end

  it "delivers to the redirect address only on staging, naming the original recipients" do
    in_environment("staging", redirect: redirect_to)

    mails = deliver
    expect(mails.size).to eq(1)
    mail = mails.first
    expect([mail.to, mail.cc, mail.bcc, mail.reply_to]).to eq([[redirect_to], nil, nil, nil])
    expect(mail.subject).to eq("[staging, for member@example.com, other@example.com, hidden@example.com] Your locker")
    expect(mail.header["X-Original-To"].to_s).to eq("member@example.com, other@example.com, hidden@example.com")
    expect(mail.header["X-Original-Reply-To"].to_s).to eq("asker@example.com")
  end

  it "sends nothing on staging when no redirect address is set" do
    in_environment("staging", redirect: " ")

    expect(deliver).to be_empty
  end

  it "delivers as addressed outside staging, even with a redirect address set" do
    in_environment("production", redirect: redirect_to)

    mail = deliver.sole
    expect([mail.to, mail.cc, mail.bcc, mail.reply_to])
      .to eq([["member@example.com"], ["other@example.com"], ["hidden@example.com"], ["asker@example.com"]])
    expect(mail.subject).to eq("Your locker")
    expect(mail.header["X-Original-To"]).to be_nil
  end
end
