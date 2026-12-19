# Adds check constraints that hold columns to a fixed list of values, without ever touching the rows: if any row
# holds a value outside its list, the migration stops with the counts and the values, and changes nothing.
#
#   include ValueCheckGuard
#   CHECKS = { memberships: { status: %w[pending paid] }, keys: { status: [0, 1, 2] } }.freeze
#   def up = add_value_checks(CHECKS)
#   def down = remove_value_checks(CHECKS)
#
# - Every column is counted before any check is added, so one run reports every column that needs settling.
# - Each check is named `<table>_<column>_check`. It is added NOT VALID and then validated, and the lock wait is
#   capped at 5 seconds, so a busy table makes the migration fail fast instead of queueing writes behind it.
# - NULL passes a check (a check passes when its expression is NULL), so a nullable column stays nullable.
# - A check that already exists is left as it is.
module ValueCheckGuard
  class ValuesOutsideList < StandardError; end

  def add_value_checks(checks)
    execute "SET LOCAL lock_timeout = '5s'"
    raise_on_values_outside(checks)
    each_check(checks) do |table, column, values|
      name = value_check_name(table, column)
      next if connection.check_constraint_exists?(table, name: name)

      add_check_constraint table, value_check_expression(column, values), name: name, validate: false
      validate_check_constraint table, name: name
    end
  end

  def remove_value_checks(checks)
    execute "SET LOCAL lock_timeout = '5s'"
    each_check(checks) do |table, column, _values|
      remove_check_constraint table, name: value_check_name(table, column), if_exists: true
    end
  end

  def value_check_name(table, column) = "#{table}_#{column}_check"

  private

  def each_check(checks)
    checks.each { |table, columns| columns.each { |column, values| yield table, column, values } }
  end

  def value_check_expression(column, values)
    "#{connection.quote_column_name(column)} IN (#{values.map { |value| connection.quote(value) }.join(', ')})"
  end

  def raise_on_values_outside(checks)
    found = []
    each_check(checks) do |table, column, values|
      rows = values_outside(table, column, values)
      next if rows.empty?

      found << "#{table}.#{column}: #{rows.map { |value, count| "#{value.inspect} (#{count})" }.join(', ')}"
    end
    return if found.empty?

    raise ValuesOutsideList,
          "Some rows hold a value the new checks do not allow, so no check was added and nothing was changed. " \
          "Settle these rows with the maintainers, then run the migration again:\n  #{found.join("\n  ")}"
  end

  # [[value as text, row count], ...] for the non-NULL values outside the list.
  def values_outside(table, column, values)
    quoted = connection.quote_column_name(column)
    select_rows(<<~SQL.squish)
      SELECT #{quoted}::text, count(*) FROM #{connection.quote_table_name(table)}
      WHERE #{quoted} IS NOT NULL AND NOT (#{value_check_expression(column, values)})
      GROUP BY 1 ORDER BY 1
    SQL
  end
end
