require "rails_helper"

RSpec.describe User, "#admin_lock! / #admin_unlock!", type: :model,
  mutant_expression: ["User#admin_lock!", "User#admin_unlock!", "User#write_and_bump_token_version",
                      "User#raise_missing_row!"] do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, :regular_user) }

  it "locks for 99 years with MAX_AUTH_ATTEMPTS attempts and bumps token_version" do
    expect { user.admin_lock! }.to change { user.reload.token_version }.by(1)
    expect(user).to have_attributes(locked: true, auth_attempts: User::MAX_AUTH_ATTEMPTS)
    expect(user.locked_until).to be > 90.years.from_now
  end

  it "raises when the row is gone, never a silent no-op (the unconditional bump)" do
    User.unscoped.where(id: user.id).delete_all
    expect { user.admin_lock! }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it "locks for exactly 99 years" do
    moment = Time.zone.local(2026, 3, 10, 12, 0, 0)
    user

    travel_to(moment) { user.admin_lock! }

    expect(User.find(user.id).locked_until).to eq(moment + 99.years)
  end

  it "stamps the row with the time of the unlock and returns the user" do
    moment = Time.zone.local(2026, 3, 10, 12, 0, 0)
    user.admin_lock!

    travel_to(moment) { expect(user.admin_unlock!).to be(user) }

    expect(User.find(user.id).updated_at).to eq(moment)
  end

  def removed_actor
    create(:user, :admin).tap { |actor| User.unscoped.where(id: actor.id).delete_all }
  end

  it "does not lock when the history row cannot be written" do
    actor = removed_actor

    expect { user.admin_lock!(by: actor) }.to raise_error(ActiveRecord::InvalidForeignKey)

    expect(User.find(user.id).locked).to be_falsey
  end

  it "does not unlock when the history row cannot be written" do
    user.admin_lock!
    actor = removed_actor

    expect { user.admin_unlock!(by: actor) }.to raise_error(ActiveRecord::InvalidForeignKey)

    expect(User.find(user.id).locked).to be(true)
  end

  it "keeps a concurrent token_version bump (e.g. a password reset between the load and the lock)" do
    stale = User.find(user.id) # loaded at version 0
    User.where(id: user.id).update_all("token_version = token_version + 1") # concurrent reset
    stale.admin_lock!
    expect(stale.token_version).to be > 1 # greater than both the stale copy (0) and the concurrent write (1)
    expect(User.find(user.id).token_version).to eq(2)
  end

  it "does not validate (a legacy-invalid row can still be locked)" do
    user.update_column(:username, "!")
    expect(user.reload).not_to be_valid
    expect { user.admin_lock! }.not_to raise_error
    expect(user.reload.locked).to be(true)
  end

  it "disconnects the user's cable connections when locking, not when unlocking" do
    remote = double(disconnect: nil)
    expect(ActionCable.server.remote_connections).to receive(:where).with(current_user: user).once.and_return(remote)
    user.admin_lock!
    user.admin_unlock!
  end

  it "bumps token_version again when an already locked account is locked again" do
    user.admin_lock!
    expect { user.admin_lock! }.to change { user.reload.token_version }.by(1)
  end

  it "unlocks without restoring the revoked token_version" do
    user.admin_lock!
    version = user.token_version
    user.admin_unlock!
    expect(user.reload).to have_attributes(locked: false, locked_until: nil, auth_attempts: 0, token_version: version)
  end
end
