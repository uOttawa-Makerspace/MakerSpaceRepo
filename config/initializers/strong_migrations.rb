# frozen_string_literal: true

# Stops a migration that code still running, or put back, would not survive (a removed or renamed column, for
# one). What to do then, and what it does not catch: "Code that does not know the new structure" in
# doc/agents/data-safety.md.

# Migrations up to this version were written before the check.
StrongMigrations.start_after = 20_261_223_110_000

# PostgreSQL's major version in the compose files: development and test check for it, whatever their server is.
StrongMigrations.target_version = 17

# Off, because they only spare the time a table is locked (or are advice about speed): the tables here are small.
# They would not keep the old code working either: a constraint added without validation refuses its writes just
# the same.
%i[
  add_column_auto_incrementing add_column_default add_column_default_callable add_column_generated_stored
  add_exclusion_constraint add_unique_constraint change_column_constraint change_column_with_not_null
  add_check_constraint validate_check_constraint change_check_constraint change_column_null_postgresql
  add_foreign_key validate_foreign_key change_foreign_key add_reference add_index add_index_columns
  add_index_partitioned
].each { |check| StrongMigrations.disable_check(check) }

# Off: the gem cannot read SQL, so it would stop every `execute`, and most migrations that copy or record data use
# it. SQL that removes or renames something is for the review to catch.
StrongMigrations.disable_check(:execute)

# change_column_null stays on although the gem's reason is lock time, so its message is ours.
StrongMigrations.error_messages[:change_column_null] = <<~MESSAGE
  Given a default, this overwrites every NULL in the column and keeps no record of which rows had one. Record those
  rows and fill them in the migration first (doc/agents/data-safety.md), then call it without a default.
MESSAGE

# The gem has no check for a dropped table or schema.
StrongMigrations.add_check do |method, _args|
  next unless %i[drop_table drop_join_table drop_schema].include?(method)

  stop!(<<~MESSAGE, header: "Dangerous operation detected")
    Code still running, or put back, may use the table or schema, and dropping one needs the maintainers' approval
    for that case. Stop using it, deploy, then drop it in a later release inside a safety_assured { ... } block.
  MESSAGE
end
