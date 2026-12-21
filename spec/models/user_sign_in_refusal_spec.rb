# frozen_string_literal: true

require "rails_helper"

# Whether the right password would sign an account in now, and if not why (the admin user inspection shows it).
# The answers follow CredentialAuthenticator: a deleted account is not found, a lock in effect comes first, then
# deactivation, then an unconfirmed email.
RSpec.describe User, "#sign_in_refusal", mutant_expression: ["User#sign_in_refusal", "User#can_sign_in?"] do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, :regular_user) }

  before { travel_to Time.zone.local(2026, 3, 10, 12, 0, 0) }

  it "is nil, and the account can sign in, for a confirmed, active, unlocked account" do
    expect(user.sign_in_refusal).to be_nil
    expect(user.can_sign_in?).to be(true)
  end

  it "says deleted for a soft-deleted account" do
    user.update_columns(deleted: true)
    expect(user.sign_in_refusal).to eq(:deleted)
    expect(user.can_sign_in?).to be(false)
  end

  it "says locked while a lock is in effect, and nothing once a timed lockout has lapsed" do
    user.update_columns(locked: true, locked_until: 5.minutes.from_now)
    expect(user.sign_in_refusal).to eq(:locked)

    user.update_columns(locked_until: 1.minute.ago)
    expect(user.sign_in_refusal).to be_nil
  end

  it "says deactivated for a deactivated account" do
    user.deactivate!
    expect(user.reload.sign_in_refusal).to eq(:deactivated)
  end

  it "says unconfirmed for an account whose email is not confirmed" do
    expect(create(:user, :regular_user_not_confirmed).sign_in_refusal).to eq(:unconfirmed)
  end

  it "names the lock before the deactivation, as the sign-in does" do
    user.deactivate!
    user.update_columns(locked: true, locked_until: 5.minutes.from_now)
    expect(user.reload.sign_in_refusal).to eq(:locked)
  end

  it "agrees with the sign-in itself for each refusal" do
    password = "asa32A353#"
    user.update_columns(confirmed: false)
    expect(CredentialAuthenticator.call(user.username, password).refusal).to eq(:unconfirmed)
    expect(user.reload.sign_in_refusal).to eq(:unconfirmed)

    user.update_columns(confirmed: true)
    user.deactivate!
    expect(CredentialAuthenticator.call(user.username, password).refusal).to eq(:inactive)
    expect(user.reload.sign_in_refusal).to eq(:deactivated)
  end
end
