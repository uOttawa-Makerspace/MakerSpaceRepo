# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261120100000_replace_unhashed_user_passwords")

# Every stored password that is not a bcrypt hash is replaced by the hash of a random secret, the account's sessions
# end, and only the account ids and the time are recorded. Runs inside the example's transaction, so every change is
# rolled back.
RSpec.describe ReplaceUnhashedUserPasswords do
  let(:conn) { ActiveRecord::Base.connection }
  let(:recorded) { conn.select_values("SELECT user_id FROM unhashed_password_replacements ORDER BY user_id") }
  let!(:hashed) { create(:user) }
  let!(:unhashed) { create(:user).tap { |u| u.update_columns(password: "PlainPassw0rd!x") } }
  let!(:hash_shaped) { create(:user).tap { |u| u.update_columns(password: "$2a$04$tooShortToBeAHash") } }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  it "replaces each value that is not a bcrypt hash, ends its sessions and records only the ids" do
    migrate(:up)

    [unhashed, hash_shaped].each do |user|
      before = user.token_version
      user.reload
      expect(BCrypt::Password.valid_hash?(user.password)).to be(true)
      expect(user.authenticate_password("PlainPassw0rd!x")).to be(false)
      expect(user.token_version).to eq(before + 1)
    end
    expect(recorded).to eq([unhashed.id, hash_shaped.id].sort)
    expect(conn.columns(:unhashed_password_replacements).map(&:name)).to eq(%w[id user_id replaced_at])
  end

  it "leaves bcrypt hashes alone" do
    expect { migrate(:up) }.not_to(change { [hashed.reload.password, hashed.token_version] })
    expect(hashed.authenticate_password("asa32A353#")).to be(true)
  end

  it "gives each account its own new hash" do
    migrate(:up)
    expect(unhashed.reload.password).not_to eq(hash_shaped.reload.password)
  end

  it "finds nothing to replace when run again" do
    migrate(:up)
    expect { migrate(:up) }.not_to(change { [unhashed.reload.password, unhashed.token_version, recorded] })
  end

  it "keeps the record and the new hashes when rolled back" do
    migrate(:up)
    replaced = unhashed.reload.password

    migrate(:down)

    expect(recorded).to eq([unhashed.id, hash_shaped.id].sort)
    expect(unhashed.reload.password).to eq(replaced)
  end
end
