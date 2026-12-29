# frozen_string_literal: true

require "rails_helper"

# Why the right password would not sign an account in now, or nil when it would. CredentialAuthenticator answers a
# correct password from it; the admin user inspection shows it.
RSpec.describe User, "#sign_in_refusal", mutant_expression: "User#sign_in_refusal" do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, :regular_user) }

  before { travel_to Time.zone.local(2026, 3, 10, 12, 0, 0) }

  it "is nil for a confirmed, active, unlocked account" do
    expect(user.sign_in_refusal).to be_nil
  end

  it "says deleted for a soft-deleted account" do
    user.update_columns(deleted: true)
    expect(user.sign_in_refusal).to eq(:deleted)
  end

  it "says locked while a lock is in effect, and nothing once a timed lockout has lapsed" do
    user.update_columns(locked: true, locked_until: 5.minutes.from_now)
    expect(user.sign_in_refusal).to eq(:locked)

    user.update_columns(locked_until: 1.minute.ago)
    expect(user.sign_in_refusal).to be_nil
  end

  it "says inactive for a deactivated account" do
    user.deactivate!
    expect(user.reload.sign_in_refusal).to eq(:inactive)
  end

  it "says unconfirmed for an account whose email is not confirmed" do
    expect(create(:user, :regular_user_not_confirmed).sign_in_refusal).to eq(:unconfirmed)
  end

  it "names the lock before the deactivation, and the deactivation before the unconfirmed email" do
    user.deactivate!
    user.update_columns(confirmed: false, locked: true, locked_until: 5.minutes.from_now)
    expect(user.reload.sign_in_refusal).to eq(:locked)

    user.update_columns(locked: false)
    expect(user.reload.sign_in_refusal).to eq(:inactive)
  end
end
