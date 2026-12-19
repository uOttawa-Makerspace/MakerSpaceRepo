# Every user has a name and a username, as the User model already requires: both
# columns become NOT NULL, each with a CHECK that it contains a non-whitespace
# character (whitespace as Postgres sees it: spaces, tabs and newlines count as blank).
# The model's presence check is at least as strict, so every value the app accepts
# passes.
#
# Users (deleted ones included) without a usable name or username are counted first
# and the migration refuses to run while any exist; they are never filled in or
# removed automatically. Each CHECK is added NOT VALID, validated on its own (SHARE
# UPDATE EXCLUSIVE, writes keep flowing) and only then is the column set NOT NULL,
# which Postgres accepts without another table scan because the validated CHECK
# already proves it. No DDL transaction wraps the migration, so each step commits
# alone and a failed run can be started again. Every ALTER waits for its lock for a
# few seconds at most and is retried, so a long transaction cannot queue sign-ins
# behind a deploy.
#
# Rehearsed on a scratch copy of a recent backup: no user had a NULL or blank name
# or username; up, down and up again ran cleanly and the users row count was the
# same before up, after up and after down.
class RequireNameAndUsernameOnUsers < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  COLUMNS = %w[name username].freeze
  LOCK_TIMEOUT = "3s".freeze
  ATTEMPTS = 5
  RETRY_PAUSE = 2

  def self.check_name(column) = "users_#{column}_present_check"

  def up
    refuse_unusable_values
    COLUMNS.each { |column| require_column(column) }
  end

  def down
    COLUMNS.each do |column|
      with_lock_timeout { change_column_null :users, column, true }
      with_lock_timeout { remove_check_constraint :users, name: self.class.check_name(column), if_exists: true }
    end
  end

  def refuse_unusable_values
    problems = COLUMNS.filter_map do |column|
      count = select_value("SELECT COUNT(*) FROM users WHERE #{column} IS NULL OR #{column} !~ '\\S'").to_i
      "#{count} users rows have no usable #{column} (NULL or blank)" if count.positive?
    end
    return if problems.empty?

    raise "#{problems.join('; ')}; decide what to do with those rows before requiring a value"
  end

  private

  def require_column(column)
    name = self.class.check_name(column)
    unless check_constraint_exists?(:users, name: name)
      check = "#{column} IS NOT NULL AND #{column} ~ '\\S'"
      with_lock_timeout { add_check_constraint :users, check, name: name, validate: false }
    end
    with_lock_timeout { validate_check_constraint :users, name: name }
    with_lock_timeout { change_column_null :users, column, false }
  end

  def with_lock_timeout
    attempt = 0
    begin
      attempt += 1
      transaction do
        execute "SET LOCAL lock_timeout = '#{LOCK_TIMEOUT}'"
        yield
      end
    rescue ActiveRecord::LockWaitTimeout
      raise if attempt >= ATTEMPTS

      say "users: lock not available, retrying (attempt #{attempt} of #{ATTEMPTS})"
      sleep RETRY_PAUSE * attempt
      retry
    end
  end
end
