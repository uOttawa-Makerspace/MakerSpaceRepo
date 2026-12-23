# frozen_string_literal: true

require "rails_helper"

RSpec.describe CredentialAuthenticator do
  let(:password) { "asa32A353#" }
  let(:user) { create(:user) }

  it "returns the user for good credentials" do
    expect(described_class.call(user.username, password)).to have_attributes(user: user, refusal: nil)
  end

  it "returns neither user nor refusal for a wrong password, counting the attempt" do
    expect(described_class.call(user.username, "x")).to have_attributes(user: nil, refusal: nil)
    expect(user.reload.auth_attempts).to eq(1)
  end

  it "answers bad credentials (not RecordNotFound) when the user is deleted between lookup and the post-failure re-fetch" do
    allow(User).to receive(:authenticate).and_wrap_original do |original, *args|
      original.call(*args).tap { User.unscoped.where(id: user.id).delete_all }
    end
    result = nil
    expect { result = described_class.call(user.username, "wrong") }.not_to raise_error
    expect(result).to have_attributes(user: nil, refusal: nil, candidate: nil)
  end

  it "answers bad credentials with no candidate when the user is soft-deleted mid-login, even inside a query-cache block" do
    allow(User).to receive(:authenticate).and_wrap_original do |original, *args|
      original.call(*args).tap { User.unscoped.where(id: user.id).update_all(deleted: true) }
    end
    result = User.cache do
      User.unscoped.find_by(id: user.id) # primes the cache with the live row
      described_class.call(user.username, "wrong")
    end
    expect(result).to have_attributes(user: nil, refusal: nil, candidate: nil)
  end

  it "refuses a lock in effect only for the correct password (no attempt counted)" do
    user.update_columns(locked: true, locked_until: 5.minutes.from_now, auth_attempts: 5)
    result = described_class.call(user.username, password)
    expect(result).to have_attributes(user: nil, refusal: :locked, candidate: user)
    expect(user.reload.auth_attempts).to eq(5)
  end

  it "answers a wrong password for a locked account as bad credentials, counting nothing" do
    user.update_columns(locked: true, locked_until: 5.minutes.from_now, auth_attempts: 5)
    expect(described_class.call(user.username, "x")).to have_attributes(user: nil, refusal: nil, candidate: nil)
    user.admin_lock!
    expect(described_class.call(user.username, "x")).to have_attributes(user: nil, refusal: nil, candidate: nil)
    expect(user.reload).to have_attributes(locked: true, auth_attempts: 5)
  end

  it "clears a lapsed timed lockout and then signs in with the correct password" do
    user.update_columns(locked: true, locked_until: 1.minute.ago, auth_attempts: 5)
    expect(described_class.call(user.username, password)).to have_attributes(user: user, refusal: nil, candidate: user)
    expect(user.reload).to have_attributes(locked: false, auth_attempts: 0)
  end

  it "clears a lapsed timed lockout and then counts a wrong password once" do
    user.update_columns(locked: true, locked_until: 1.minute.ago, auth_attempts: 5)
    result = described_class.call(user.username, "x")
    expect(result).to have_attributes(user: nil, refusal: nil, candidate: user)
    expect(user.reload).to have_attributes(locked: false, auth_attempts: 1)
  end

  it "names the deactivated or unconfirmed account as the candidate, with no user" do
    User.unscoped.where(id: user.id).update_all(deactivated_at: Time.current)
    expect(described_class.call(user.username, password)).to have_attributes(user: nil, refusal: :inactive, candidate: user)
    User.unscoped.where(id: user.id).update_all(deactivated_at: nil, confirmed: false)
    expect(described_class.call(user.username, password)).to have_attributes(user: nil, refusal: :unconfirmed, candidate: user)
  end

  it "refuses a deactivated account before an unconfirmed one" do
    User.unscoped.where(id: user.id).update_all(deactivated_at: Time.current, confirmed: false)
    expect(described_class.call(user.username, password).refusal).to eq(:inactive)
  end

  it "refuses a deactivated account that is also locked as locked" do
    User.unscoped.where(id: user.id)
        .update_all(deactivated_at: Time.current, locked: true, locked_until: 5.minutes.from_now)
    expect(described_class.call(user.username, password))
      .to have_attributes(user: nil, refusal: :locked, candidate: user)
  end

  it "refuses a deactivated account whose timed lockout has lapsed as inactive, clearing the lock" do
    User.unscoped.where(id: user.id)
        .update_all(deactivated_at: Time.current, locked: true, locked_until: 1.minute.ago)
    expect(described_class.call(user.username, password))
      .to have_attributes(user: nil, refusal: :inactive, candidate: user)
    expect(user.reload.locked).to be(false)
  end

  it "answers a soft-deleted account as an unknown login" do
    User.unscoped.where(id: user.id).update_all(deleted: true)
    expect(described_class.call(user.username, password)).to have_attributes(user: nil, refusal: nil, candidate: nil)
  end

  it "refuses inactive and unconfirmed accounts after a correct password" do
    User.unscoped.where(id: user.id).update_all(deactivated_at: Time.current)
    expect(described_class.call(user.username, password).refusal).to eq(:inactive)
    User.unscoped.where(id: user.id).update_all(deactivated_at: nil, confirmed: false)
    expect(described_class.call(user.username, password).refusal).to eq(:unconfirmed)
  end

  it "words the wait only for a timed lockout" do
    user.update_columns(locked: true, locked_until: 5.minutes.from_now)
    expect(described_class.lock_wait_suffix(user)).to match(/\A or wait .*minutes\z/)
    user.admin_lock!
    expect(described_class.lock_wait_suffix(user)).to eq("")
  end

  it "words the wait of a timed lockout exactly, and nothing without an account or a lock" do
    expect([described_class.lock_wait_suffix(nil), described_class.lock_wait_suffix(user)]).to eq(["", ""])

    user.update_columns(locked: true, locked_until: 5.minutes.from_now)
    expect(described_class.lock_wait_suffix(user)).to eq(" or wait 5 minutes")
  end

  it "words the refusal of a locked account, with the wait of a timed lockout" do
    user.update_columns(locked: true, locked_until: 5.minutes.from_now)

    expect(described_class.locked_message(user, support_email: "help@example.test"))
      .to eq("Your account has been locked due to too many failed login attempts. Use the unlock link in your " \
             "email or contact an administrator at help@example.test to unlock your account or wait 5 minutes.")
  end
end

RSpec.describe CredentialAuthenticator, "#candidate" do
  let(:user) { create(:user) }

  it "is the named account, fresh after a failed attempt" do
    user.update_columns(auth_attempts: 4)
    result = described_class.call(user.username, "wrong")
    expect(result.candidate).to eq(user)
    expect(result.candidate.auth_attempts).to eq(5)
  end

  it "is nil for an unknown login and the user on success" do
    expect(described_class.call("nobody", "x").candidate).to be_nil
    expect(described_class.call(user.username, "asa32A353#").candidate).to eq(user)
  end
end

# Users made by the factory always hold a hash at the lowest bcrypt cost (4). The examples set the engine cost,
# which is what new hashes get, to 5 (or 4 where the stored hash is already current).
RSpec.describe CredentialAuthenticator, "password hash cost" do
  let(:password) { "asa32A353#" }
  let(:user) { create(:user) }

  around do |example|
    original = BCrypt::Engine.cost
    BCrypt::Engine.cost = 5
    example.run
  ensure
    BCrypt::Engine.cost = original
  end

  it "stores a correct password again at the current cost when the stored hash is at a lower one" do
    old_hash = user.password
    result = described_class.call(user.username, password)
    expect(result.user).to eq(user)
    stored = user.reload.password
    expect(stored).not_to eq(old_hash)
    expect(BCrypt::Password.new(stored).cost).to eq(5)
    expect(BCrypt::Password.new(stored)).to eq(password)
  end

  it "stores a password sent as a number again, and the stored hash still verifies the digits" do
    user.password = BCrypt::Password.create("123456", cost: 4).to_s
    user.save!(validate: false)
    expect(described_class.call(user.username, 123_456).user).to eq(user)
    stored = BCrypt::Password.new(user.reload.password)
    expect(stored.cost).to eq(5)
    expect(stored).to eq("123456")
  end

  it "changes only the password column" do
    before = user.reload.attributes.except("password", "updated_at")
    described_class.call(user.username, password)
    expect(user.reload.attributes.except("password", "updated_at")).to eq(before)
  end

  it "leaves a hash already at the current cost byte for byte unchanged" do
    BCrypt::Engine.cost = 4
    hash = user.password
    described_class.call(user.username, password)
    expect(user.reload.password).to eq(hash)
  end

  it "changes nothing for a wrong password" do
    hash = user.password
    described_class.call(user.username, "wrong")
    expect(user.reload.password).to eq(hash)
  end

  it "stores the hash again when the correct password meets a deactivated account" do
    account = create(:user, deactivated_at: Time.current)
    hash = account.password
    expect(described_class.call(account.username, password).refusal).to eq(:inactive)
    expect(account.reload.password).not_to eq(hash)
  end

  it "leaves the hash of a locked account alone" do
    account = create(:user, locked: true, locked_until: 5.minutes.from_now)
    hash = account.password
    expect(described_class.call(account.username, password).refusal).to eq(:locked)
    expect(account.reload.password).to eq(hash)
  end
end

# A login that names no account still does one real bcrypt comparison, so it takes about as long as a
# login for an account that exists. The examples watch the bcrypt work (hash computations), not how the
# code gets there.
RSpec.describe CredentialAuthenticator, "dummy comparison" do
  let(:password) { "asa32A353#" }
  let(:salts) { [] }
  let(:secrets) { [] }

  before do
    # Warm up so the one-time creation of the fixed hash is not counted below.
    described_class.call("nobody-here", "x")
    allow(BCrypt::Engine).to receive(:hash_secret).and_wrap_original do |original, secret, salt|
      salts << salt
      secrets << secret
      original.call(secret, salt)
    end
  end

  it "does the same single computation for a soft-deleted account as for an unknown login" do
    user = create(:user)
    user.update!(deleted: true)
    salts.clear
    described_class.call(user.username, password)
    expect(salts.size).to eq(1)
  end

  it "does exactly one bcrypt computation, at the current cost, for a login that matches no account" do
    described_class.call("nobody-here", "x")
    expect(salts.size).to eq(1)
    expect(salts.first[4, 2].to_i).to eq(BCrypt::Engine.cost)
  end

  it "computes against the password that was sent, as text" do
    described_class.call("nobody-here", "typed-password")
    described_class.call("nobody-here", 123_456)
    described_class.call("nobody-here", nil)
    expect(secrets).to eq(["typed-password", "123456", ""])
  end

  it "does the same single computation whatever the password" do
    described_class.call("nobody-here", "")
    described_class.call("nobody-here", 123_456)
    described_class.call("nobody-here", nil)
    expect(salts.size).to eq(3)
  end

  it "does no extra computation for a login that names an account (one for a wrong password, one for the right one)" do
    account = create(:user)
    salts.clear
    described_class.call(account.username, "wrong")
    expect(salts.size).to eq(1)
    salts.clear
    described_class.call(account.username, password)
    expect(salts.size).to eq(1)
  end
end
