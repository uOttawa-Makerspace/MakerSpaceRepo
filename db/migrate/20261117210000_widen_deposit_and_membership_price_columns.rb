# frozen_string_literal: true

# Stores the key deposit (key_transactions.deposit_amount, numeric(5,2)) and the membership tier prices
# (membership_tiers.internal_price and external_price, numeric(8,2)) as numeric(10,2), the type every other
# stored dollar amount uses. The columns keep their names, defaults and NOT NULL, so no reader or writer changes.
#
# Widening keeps the scale (2), so no value can change. The migration still checks it: before anything changes
# it counts the values that would not survive the new type, and stops naming the count if one would not. It then
# copies every row's old value, with its row id, to a record table in the `archive` schema
# (archive.key_transaction_deposit_amounts, archive.membership_tier_prices, with archived_at), changes the types,
# and checks that every row still holds its archived value, stopping (and rolling back whole) if one does not.
#
# down puts the old types back and drops the record tables. It stops, changing nothing, if a value written since
# no longer fits the old type (a deposit of 1000.00 or more, a tier price of 1000000.00 or more), naming the count.
# Every other value fits the old type exactly, so each row keeps the value it holds: a row nobody edited since
# holds its archived value again, and an edit made since is kept.
#
# The archive schema is the one 20261116200000 (ArchiveUnusedLegacyTables) created. db/schema.rb lists only the
# public schema, so the record tables are not in it; see doc/maintenance.md.
class WidenDepositAndMembershipPriceColumns < ActiveRecord::Migration[8.1]
  # table => [record table, row id column, columns, old type, smallest value the old type cannot hold]
  COLUMNS = {
    "key_transactions" => ["archive.key_transaction_deposit_amounts", "key_transaction_id", %w[deposit_amount],
                           "numeric(5,2)", 1000],
    "membership_tiers" => ["archive.membership_tier_prices", "membership_tier_id", %w[internal_price external_price],
                           "numeric(8,2)", 1_000_000]
  }.freeze
  NEW_TYPE = "numeric(10,2)"

  # Each ALTER rewrites a small table (233 and 4 rows on the 2026-11-14 backup) under an exclusive lock; a lock
  # wait longer than this fails the migration, which rolls back whole, instead of queueing requests behind it.
  LOCK_TIMEOUT = "SET LOCAL lock_timeout = '5s'"

  def up
    execute LOCK_TIMEOUT
    refuse_any_changed_value!
    COLUMNS.each do |table, (archive, id_column, columns, _)|
      execute "CREATE TABLE #{archive} AS SELECT id AS #{id_column}, #{columns.join(', ')}, now() AS archived_at " \
              "FROM #{table} ORDER BY id"
      execute "ALTER TABLE #{archive} ADD PRIMARY KEY (#{id_column})"
      change_types(table, columns, NEW_TYPE)
      check_archived_values!(table, archive, id_column, columns)
    end
  end

  def down
    execute LOCK_TIMEOUT
    refuse_any_value_too_large!
    COLUMNS.each do |table, (archive, _, columns, old_type, _)|
      change_types(table, columns, old_type)
      execute "DROP TABLE #{archive}"
    end
  end

  private

  def refuse_any_changed_value!
    COLUMNS.each do |table, (_, _, columns)|
      refuse_if_any(table, columns, "would change as #{NEW_TYPE}") { |c| "#{c}::#{NEW_TYPE} IS DISTINCT FROM #{c}" }
    end
  end

  def refuse_any_value_too_large!
    COLUMNS.each do |table, (_, _, columns, old_type, limit)|
      refuse_if_any(table, columns, "do not fit #{old_type}") { |c| "abs(#{c}) >= #{limit}" }
    end
  end

  def refuse_if_any(table, columns, what)
    columns.each do |column|
      count = select_value("SELECT COUNT(*) FROM #{table} WHERE #{yield(column)}").to_i
      raise "#{count} value(s) of #{table}.#{column} #{what}, so nothing was changed" if count.positive?
    end
  end

  def change_types(table, columns, type)
    alters = columns.map { |column| "ALTER COLUMN #{column} TYPE #{type} USING #{column}::#{type}" }
    execute "ALTER TABLE #{table} #{alters.join(', ')}"
  end

  def check_archived_values!(table, archive, id_column, columns)
    differs = columns.map { |column| "a.#{column} IS DISTINCT FROM t.#{column}" }.join(" OR ")
    rows = select_value("SELECT COUNT(*) FROM #{table}").to_i
    archived = select_value("SELECT COUNT(*) FROM #{archive}").to_i
    changed = select_value(
      "SELECT COUNT(*) FROM #{archive} a JOIN #{table} t ON t.id = a.#{id_column} WHERE #{differs}"
    ).to_i
    return if rows == archived && changed.zero?

    raise "#{table}: #{rows} rows, #{archived} archived, #{changed} changed by the new type, so nothing was changed"
  end
end
