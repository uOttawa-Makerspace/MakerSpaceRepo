# frozen_string_literal: true

# Replaces every users.password value that is not a bcrypt hash with the bcrypt hash of a fresh random secret, and
# bumps the account's token_version so any session it has ends. Sign-in cannot check such a value, so these
# accounts could not sign in with it; the person sets a new password with "forgot password". No mail is sent.
#
# The old values are not kept anywhere, on purpose: no copy, no log line, no record of them. Only the ids of the
# accounts changed and the time are recorded, in unhashed_password_replacements (no foreign key, so the record
# outlives a deleted account). Running it again finds nothing left to replace.
#
# Rolling back cannot bring the old values back, and is not meant to: down leaves the record table in place and
# changes nothing.
class ReplaceUnhashedUserPasswords < ActiveRecord::Migration[8.1]
  # The shape BCrypt::Password.valid_hash? accepts.
  BCRYPT_HASH = '^\$[0-9a-z]{2}\$[0-9]{2}\$[A-Za-z0-9./]{53}$'

  def up
    create_table :unhashed_password_replacements, if_not_exists: true do |t|
      t.bigint :user_id, null: false
      t.datetime :replaced_at, null: false
      t.index :user_id
    end

    select_values("SELECT id FROM users WHERE password !~ #{quote(BCRYPT_HASH)} ORDER BY id").each do |id|
      replace_password(id)
    end
  end

  def down; end

  private

  # Called on the connection rather than through the migration, so the statement is not printed, and the new hash
  # is a bound value rather than part of the SQL text.
  def replace_password(id)
    password = ActiveRecord::Relation::QueryAttribute.new(
      "password", BCrypt::Password.create(SecureRandom.base58(32)).to_s, ActiveRecord::Type::String.new
    )
    connection.exec_update(
      "UPDATE users SET password = $1, token_version = token_version + 1 WHERE id = #{Integer(id)}", "SQL", [password]
    )
    connection.exec_insert(
      "INSERT INTO unhashed_password_replacements (user_id, replaced_at) VALUES (#{Integer(id)}, now())", "SQL"
    )
  end

  def quote(value) = connection.quote(value)
end
