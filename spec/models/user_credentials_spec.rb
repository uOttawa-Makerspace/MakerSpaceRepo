# frozen_string_literal: true

require "rails_helper"

# Passwords, tokens and email addresses as User stores and hands them out. Every password here is made up.
RSpec.describe User, "#store_new_password!", type: :model, mutant_expression: ["User#store_new_password!",
                                                                 "User#write_and_bump_token_version"] do
  let(:user) { create(:user, :regular_user) }
  let(:new_password) { "Violet-Harbour-4821!" }

  def lock!(account, locked_until)
    account.update_columns(locked: true, locked_until: locked_until, auth_attempts: User::MAX_AUTH_ATTEMPTS)
  end

  def stored(account)
    User.find(account.id)
  end

  it "stores the hash, ends older credentials once and returns a user that matches the row" do
    expect(user.authenticate_password(new_password)).to be(false)
    version = user.token_version
    user.update_columns(updated_at: 1.day.ago)

    expect(user.store_new_password!(new_password)).to be(user)

    row = stored(user)
    expect(row.authenticate_password(new_password)).to be(true)
    expect(user.authenticate_password(new_password)).to be(true)
    expect([row.token_version, user.token_version]).to eq([version + 1, version + 1])
    expect(user.updated_at).to be_within(0.001).of(row.updated_at)
    expect(user.password_confirmation.to_s == user.password.to_s).to be(true)
    expect(user).not_to be_changed
  end

  it "leaves a failed-login lockout in place unless asked to clear it" do
    lock!(user, 4.minutes.from_now)
    locked_until = stored(user).locked_until

    user.store_new_password!(new_password)

    expect(stored(user))
      .to have_attributes(locked: true, auth_attempts: User::MAX_AUTH_ATTEMPTS, locked_until: locked_until)
  end

  it "clears a failed-login lockout in the same write when asked" do
    lock!(user, 4.minutes.from_now)

    statements = capture_queries { user.store_new_password!(new_password, clear_timed_lock: true) }

    expect(statements.grep(/UPDATE "?users/).size).to eq(1)
    expect(stored(user)).to have_attributes(locked: false, auth_attempts: 0, locked_until: nil)
    expect(user).to have_attributes(locked: false, auth_attempts: 0, locked_until: nil)
  end

  it "leaves the lockout and the instance alone when it was asked to clear it but the credentials were ended" do
    lock!(user, 4.minutes.from_now)
    stale = User.find(user.id)
    loaded = stale.attributes.slice("locked", "auth_attempts", "locked_until")
    stored_hash = stale.password
    User.find(user.id).bump_token_version!

    expect { stale.store_new_password!(new_password, clear_timed_lock: true) }
      .to raise_error(ActiveRecord::StaleObjectError)

    expect(stored(user).attributes.slice("locked", "auth_attempts", "locked_until")).to eq(loaded)
    expect(stale.attributes.slice("locked", "auth_attempts", "locked_until")).to eq(loaded)
    expect(stale.password == stored_hash).to be(true)
    expect(stale).not_to be_changed
  end

  it "never clears an admin lock" do
    lock!(user, 99.years.from_now)

    user.store_new_password!(new_password, clear_timed_lock: true)

    expect(stored(user)).to have_attributes(locked: true, auth_attempts: User::MAX_AUTH_ATTEMPTS)
    expect(stored(user).locked_until).to be > 90.years.from_now
  end

  it "keeps the failed attempts of an account that is not locked" do
    user.update_columns(auth_attempts: 3)

    user.store_new_password!(new_password, clear_timed_lock: true)

    expect(stored(user).auth_attempts).to eq(3)
  end

  it "writes nothing, and leaves the instance as loaded, when the credentials were ended meanwhile" do
    stale = User.find(user.id)
    stored_hash = stale.password
    user.admin_lock!

    expect { stale.store_new_password!(new_password) }.to raise_error(ActiveRecord::StaleObjectError) { |error|
      expect(error.record).to be(stale)
      expect(error.message).to eq("Attempted to store a new password for a stale object: User.")
    }

    expect([stored(user).password == stored_hash, stale.password == stored_hash]).to eq([true, true])
    expect(stale).not_to be_changed
  end

  it "keeps the other unsaved changes of the instance when nothing is written" do
    stale = User.find(user.id)
    user.admin_lock!
    stale.name = "Unsaved Name"

    expect { stale.store_new_password!(new_password) }.to raise_error(ActiveRecord::StaleObjectError)

    expect(stale.changes.keys).to eq(["name"])
  end
end

RSpec.describe User, "#write_and_bump_token_version", type: :model do
  include ActiveSupport::Testing::TimeHelpers

  it "gives the instance the time the row was stamped with" do
    user = create(:user, :regular_user)
    moment = Time.zone.local(2026, 3, 10, 12, 0, 0)

    travel_to(moment) { user.admin_lock! }

    expect([user.updated_at, User.find(user.id).updated_at]).to eq([moment, moment])
  end
end

RSpec.describe User, "#pword=", type: :model do
  let(:new_password) { "Violet-Harbour-4821!" }

  it "moves a saved account to the next token version and fills in the confirmation" do
    user = create(:user, :regular_user)
    version = user.token_version

    user.pword = new_password

    expect(user.token_version).to eq(version + 1)
    expect(user.password_confirmation.to_s == user.password.to_s).to be(true)
  end

  it "leaves the token version of an account not yet saved" do
    user = build(:user, :regular_user)

    user.pword = new_password

    expect(user.token_version).to eq(0)
  end
end

RSpec.describe User, "#pword_plaintext_strength", type: :model do
  let(:user) do
    create(:user, :regular_user, name: "Robin Sample", username: "wanderingotter", email: "marmalade@example.com")
  end

  def refusals(plain)
    user.pword = plain
    user.valid?
    user.errors[:password]
  end

  it "refuses a password built on the username, saying why" do
    expect(refusals("wanderingotter#4821")).to include("is too similar to your username")
  end

  it "refuses a password built on the email address, saying why" do
    expect(refusals("marmalade#4821Qz")).to eq(["is too similar to your email"])
  end

  it "accepts a password that uses neither" do
    expect(refusals("Violet-Harbour-4821!")).to be_empty
  end
end

RSpec.describe User, "#plaintext_password_problems", type: :model do
  let(:user) do
    create(:user, :regular_user, name: "Robin Sample", username: "wanderingotter", email: "marmalade@example.com")
  end
  let(:strong) { "Violet-Harbour-4821!" }

  it "finds none in a strong password and leaves it assigned with its confirmation" do
    expect(user.plaintext_password_problems(strong)).to eq([])

    expect([user.password, user.password_confirmation]).to eq([strong, strong])
  end

  it "reports a blank password as missing and nothing else" do
    expect(user.plaintext_password_problems("")).to eq(["Password This field is required."])
    expect(user.plaintext_password_problems(nil)).to eq(["Password This field is required."])
  end

  it "refuses a password built on the username" do
    expect(user.plaintext_password_problems("wanderingotter#4821"))
      .to include("Password is too similar to your username")
  end

  it "refuses a password built on the email address" do
    expect(user.plaintext_password_problems("marmalade#4821Qz")).to eq(["Password is too similar to your email"])
  end

  it "forgets errors left from an earlier check" do
    user.plaintext_password_problems("")

    expect(user.plaintext_password_problems(strong)).to eq([])
    expect(user.errors).to be_empty
  end
end

RSpec.describe User, "#serializable_hash", type: :model, mutant_expression: "User#serializable_hash" do
  let(:user) { create(:user, :regular_user, name: "Robin Sample", username: "wanderingotter") }

  it "leaves the secrets out even when they are asked for" do
    hash = user.serializable_hash(only: [:id, :username, :password, "access_token"])

    expect(hash).to eq("id" => user.id, "username" => "wanderingotter")
  end

  it "takes a single field to show" do
    expect(user.serializable_hash(only: :username)).to eq("username" => "wanderingotter")
  end

  it "leaves out the fields it is told to, as well as the secrets" do
    keys = user.serializable_hash(except: [:name]).keys

    expect(keys).to include("username")
    expect(keys).not_to include("name", "password", "access_token")
  end

  it "does not change the options the caller passed" do
    options = { only: [:id] }

    user.serializable_hash(options)

    expect(options).to eq(only: [:id])
  end

  it "takes a single field to leave out" do
    keys = user.serializable_hash(except: :name).keys

    expect(keys).to include("username")
    expect(keys).not_to include("name", "password")
  end
end

RSpec.describe User, "#only_email_taken?", type: :model do
  let!(:existing) { create(:user, :regular_user, email: "taken@example.com") }

  def sign_up(**attributes)
    build(:user, :regular_user, name: "Robin Sample", email: "taken@example.com", **attributes)
  end

  it "is true, with no error left, when the address is the only thing in the way" do
    user = sign_up

    expect(user.only_email_taken?).to be(true)
    expect(user.errors).to be_empty
  end

  it "is true when the address belongs to a deleted account" do
    existing.soft_delete!

    expect(sign_up.only_email_taken?).to be(true)
  end

  it "is false when the taken address is also badly formed" do
    existing.update_columns(email: "not-an-address")

    expect(sign_up(email: "not-an-address").only_email_taken?).to be(false)
  end

  it "is false for a valid sign-up with a free address" do
    expect(sign_up(email: "free@example.com").only_email_taken?).to be(false)
  end

  it "is false, keeping the other error, when something else is wrong too" do
    user = sign_up(name: "")

    expect(user.only_email_taken?).to be(false)
    expect(user.errors[:name]).not_to be_empty
  end

  it "is false when the address is free and something else is wrong" do
    expect(sign_up(email: "free@example.com", name: "").only_email_taken?).to be(false)
  end
end

RSpec.describe User, "#email_held_by_any_account?", type: :model do
  let!(:existing) { create(:user, :regular_user, email: "taken@example.com") }

  it "counts a deleted account" do
    existing.soft_delete!

    expect(build(:user, email: "Taken@Example.com").email_held_by_any_account?).to be(true)
  end

  it "is false for a free address" do
    expect(build(:user, email: "free@example.com").email_held_by_any_account?).to be(false)
  end
end

RSpec.describe User, "#confirm_email!", type: :model do
  it "stores the confirmation even on a record that no longer passes validation, and returns the user" do
    user = create(:user, :regular_user_not_confirmed)
    user.update_columns(gender: "stale value")

    expect(user.confirm_email!).to be(user)

    expect(User.find(user.id).confirmed).to be(true)
  end

  it "returns nothing when the address was confirmed since the record was loaded" do
    user = create(:user, :regular_user_not_confirmed)
    stale = User.find(user.id)
    user.confirm_email!

    expect(stale.confirm_email!).to be_nil
    expect(User.find(user.id).confirmed).to be(true)
  end
end

RSpec.describe User, "#count_reauth_attempt!", type: :model do
  let(:user) { create(:user, :regular_user) }

  def count(account, max: 2)
    account.count_reauth_attempt!(max: max, window: 1.hour)
  end

  def version_of(account)
    User.find(account.id).token_version
  end

  it "counts each account on its own" do
    other = create(:user, :regular_user)

    expect([count(user), count(user), count(other)]).to eq([1, 2, 1])
  end

  it "ends every credential only once the limit is passed" do
    version = version_of(user)

    2.times { count(user) }
    at_limit = version_of(user)
    count(user)

    expect([at_limit, version_of(user)]).to eq([version, version + 1])
  end

  it "does not end them again for a copy loaded before they were ended" do
    stale = User.find(user.id)
    version = version_of(user)
    user.admin_lock!

    count(stale, max: 0)

    expect(version_of(user)).to eq(version + 1)
  end
end

RSpec.describe User, "#token", type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) do
    create(:user, :regular_user).tap { |account| account.update_columns(token_version: 3) }
  end

  def claims(token)
    JWT.decode(token, Rails.application.credentials.secret_key_base, true, algorithm: "HS256").first
  end

  it "carries the account, its token version and a 14 day expiry" do
    freeze_time

    expect(claims(user.token)).to eq("user_id" => user.id, "ver" => 3, "exp" => 14.days.from_now.to_i)
  end

  it "expires when the caller says" do
    expiry = 1.hour.from_now.to_i

    expect(claims(user.token(expiry))["exp"]).to eq(expiry)
  end
end
