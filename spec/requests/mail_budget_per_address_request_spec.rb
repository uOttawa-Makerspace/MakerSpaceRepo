# frozen_string_literal: true

require "rails_helper"

# The hourly budget of account mails (three per address and per kind of mail: a confirmation link, a password reset)
# is counted per address and per kind, and the count starts again an hour after it began. Counted in the database
# (RateLimitCounter), as in production.
RSpec.describe "Account mail budget per address", type: :request,
  mutant_expression: "SessionsController#mail_budget_left?" do
  include ActiveSupport::Testing::TimeHelpers

  let(:deliveries) { ActionMailer::Base.deliveries }
  let!(:first_user) { create(:user, :regular_user_not_confirmed, email: "first.member@example.test") }
  let!(:second_user) { create(:user, :regular_user_not_confirmed, email: "second.member@example.test") }

  before { block_external_http! }

  def resend_confirmation(user)
    perform_enqueued_jobs { post resend_confirmation_users_path, params: { user: { email: user.email } } }
  end

  def reset_password(user)
    perform_enqueued_jobs { patch reset_password_path, params: { email: user.email } }
  end

  def mails_to(user)
    deliveries.count { |mail| mail.to == [user.email] }
  end

  it "counts each address on its own" do
    4.times { resend_confirmation(first_user) }
    resend_confirmation(second_user)

    expect(mails_to(first_user)).to eq(3)
    expect(mails_to(second_user)).to eq(1)
  end

  it "counts each kind of mail on its own" do
    4.times { resend_confirmation(first_user) }
    reset_password(first_user)

    expect(deliveries.count { |mail| mail.subject == "Makerepo | Please confirm your email" }).to eq(3)
    expect(deliveries.count { |mail| mail.subject == "Reset your MakerRepo password" }).to eq(1)
  end

  it "mails again once an hour has passed since the first mail, and not before" do
    travel_to(Time.zone.local(2026, 3, 10, 12, 0, 0)) do
      3.times { resend_confirmation(first_user) }
      expect(mails_to(first_user)).to eq(3)

      travel 59.minutes
      resend_confirmation(first_user)
      expect(mails_to(first_user)).to eq(3)

      travel 2.minutes
      resend_confirmation(first_user)
      expect(mails_to(first_user)).to eq(4)
    end
  end
end
