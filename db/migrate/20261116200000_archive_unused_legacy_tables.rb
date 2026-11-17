# frozen_string_literal: true

# Moves the tables nothing reads any more out of the app's schema into a schema named
# `archive`, so their rows stay in the database, intact, and the app no longer sees them:
#
#   - discount_codes and price_rules (the retired Shopify price-rule flow; coupons are
#     CouponCode rows now);
#   - friendly_id_slugs (the gem is not used) and proficient_projects_users (never read);
#   - job_order_options and the job_order_quote* tables (the 2025 move to tasks and the
#     2026-11-03 repairs copied them to task options, task quotes, task quote options and
#     quote line items);
#   - print_orders (imported as job orders on 2026-11-03, see legacy_print_order_id).
#
# ALTER TABLE ... SET SCHEMA keeps each table's rows, indexes, sequences and constraints.
# Foreign keys between a moved table and a table that stays are dropped, so deleting a user,
# a job order or a job option is not blocked by an archived row; each dropped key is recorded
# in archive.dropped_foreign_keys (table, name, definition). Keys between two moved tables
# stay as they are.
#
# cc_moneys.discount_code_id is archived too: its values go to archive.cc_money_discount_codes
# (keyed by cc_money id), then the column is removed. No attachment row is changed.
#
# Before anything changes, the migration checks that every legacy row it hides is
# represented in its new home (PROOFS), and stops naming the counts if one is not. Old
# quotes that belong to no order are not represented anywhere; they are archived as they are
# and their count is printed.
#
# down moves every table back, puts the column and its values back, recreates every recorded
# foreign key, and drops the record tables and the archive schema. It stops, changing nothing,
# if a key can no longer be restored (a row it referenced was deleted since).
#
# db/schema.rb lists only the schemas on the search path (public), so the archive schema
# and its tables are not in it; see doc/maintenance.md.
class ArchiveUnusedLegacyTables < ActiveRecord::Migration[8.1]
  SCHEMA = "archive"
  TABLES = %w[
    discount_codes price_rules friendly_id_slugs proficient_projects_users
    job_order_options
    job_order_quotes job_order_quote_services job_order_quote_options job_order_quote_type_extras
    print_orders
  ].freeze
  FOREIGN_KEYS = "#{SCHEMA}.dropped_foreign_keys".freeze
  CC_MONEY_CODES = "#{SCHEMA}.cc_money_discount_codes".freeze

  # What must hold before the move: each query counts the legacy rows with no copy in their new home.
  PROOFS = {
    "print orders with no job order of that legacy_print_order_id" => <<~SQL,
      SELECT COUNT(*) FROM print_orders p
      WHERE NOT EXISTS (SELECT 1 FROM job_orders jo WHERE jo.legacy_print_order_id = p.id)
    SQL
    "print order files whose blob is on no task of the imported job order" => <<~SQL,
      SELECT COUNT(*) FROM active_storage_attachments a
      WHERE a.record_type = 'PrintOrder' AND NOT EXISTS (
        SELECT 1 FROM job_orders jo JOIN job_tasks t ON t.job_order_id = jo.id
        JOIN active_storage_attachments b ON b.record_type = 'JobTask' AND b.record_id = t.id AND b.blob_id = a.blob_id
        WHERE jo.legacy_print_order_id = a.record_id)
    SQL
    "order options with no task option of that option on the order" => <<~SQL,
      SELECT COUNT(*) FROM job_order_options oo
      WHERE NOT EXISTS (SELECT 1 FROM job_tasks t JOIN job_task_options tto ON tto.job_task_id = t.id
                        WHERE t.job_order_id = oo.job_order_id AND tto.job_option_id = oo.job_option_id)
    SQL
    "order option files whose blob is on no task option of the order" => <<~SQL,
      SELECT COUNT(*) FROM active_storage_attachments a
      JOIN job_order_options oo ON oo.id = a.record_id
      WHERE a.record_type = 'JobOrderOption' AND NOT EXISTS (
        SELECT 1 FROM job_tasks t JOIN job_task_options tto ON tto.job_task_id = t.id
        JOIN active_storage_attachments b ON b.record_type = 'JobTaskOption' AND b.record_id = tto.id AND b.blob_id = a.blob_id
        WHERE t.job_order_id = oo.job_order_id)
    SQL
    "old quote services of an order with no quoted task for that service" => <<~SQL,
      SELECT COUNT(*) FROM job_order_quote_services s JOIN job_orders o ON o.job_order_quote_id = s.job_order_quote_id
      WHERE NOT EXISTS (SELECT 1 FROM job_tasks t JOIN job_task_quotes q ON q.job_task_id = t.id
                        WHERE t.job_order_id = o.id AND t.job_service_id = s.job_service_id)
    SQL
    "old quote options of an order with no task quote option for that option" => <<~SQL,
      SELECT COUNT(*) FROM job_order_quote_options x JOIN job_orders o ON o.job_order_quote_id = x.job_order_quote_id
      WHERE NOT EXISTS (SELECT 1 FROM job_tasks t JOIN job_task_quotes q ON q.job_task_id = t.id
                        JOIN job_task_quote_options p ON p.job_task_quote_id = q.id
                        WHERE t.job_order_id = o.id AND p.job_option_id = x.job_option_id)
    SQL
    "old quote type extras of an order with no quote line item of that price" => <<~SQL
      SELECT COUNT(*) FROM job_order_quote_type_extras e JOIN job_orders o ON o.job_order_quote_id = e.job_order_quote_id
      WHERE NOT EXISTS (SELECT 1 FROM job_quote_line_items li WHERE li.job_order_id = o.id AND li.price IS NOT DISTINCT FROM e.price)
    SQL
  }.freeze

  # The moves take ALTER locks on live tables (users, job_orders, job_options, cc_moneys and others); a lock wait
  # longer than this fails the migration, which rolls back whole, instead of queueing every request behind it.
  LOCK_TIMEOUT = "SET LOCAL lock_timeout = '5s'"

  def up
    execute LOCK_TIMEOUT
    check_proofs!
    say "old quotes on no order, archived as they are: #{select_value(<<~SQL.squish)}"
      SELECT COUNT(*) FROM job_order_quotes q WHERE NOT EXISTS (SELECT 1 FROM job_orders o WHERE o.job_order_quote_id = q.id)
    SQL

    execute "CREATE SCHEMA #{SCHEMA}"
    drop_crossing_foreign_keys
    archive_cc_money_discount_codes
    TABLES.each { |table| execute "ALTER TABLE public.#{table} SET SCHEMA #{SCHEMA}" }
  end

  def down
    execute LOCK_TIMEOUT
    TABLES.each { |table| execute "ALTER TABLE #{SCHEMA}.#{table} SET SCHEMA public" }
    restore_cc_money_discount_codes
    restore_foreign_keys
    execute "DROP SCHEMA #{SCHEMA}"
  end

  private

  def check_proofs!
    failing = PROOFS.filter_map do |what, sql|
      count = select_value(sql).to_i
      "#{what}: #{count}" if count.positive?
    end
    return if failing.empty?

    raise "Legacy rows are not all copied to their new home, so nothing was archived: #{failing.join('; ')}"
  end

  def table_list = TABLES.map { |table| connection.quote(table) }.join(", ")

  # Keys from a moved table to one that stays, or the other way round, recorded before they are dropped.
  def drop_crossing_foreign_keys
    execute <<~SQL
      CREATE TABLE #{FOREIGN_KEYS} AS
      SELECT c.conrelid::regclass::text AS table_name, c.conname::text AS constraint_name,
             pg_get_constraintdef(c.oid) AS definition, now() AS archived_at
      FROM pg_constraint c
      WHERE c.contype = 'f' AND c.connamespace = 'public'::regnamespace
        AND (c.conrelid::regclass::text IN (#{table_list})) <> (c.confrelid::regclass::text IN (#{table_list}))
      ORDER BY 1, 2
    SQL
    execute "ALTER TABLE #{FOREIGN_KEYS} ADD PRIMARY KEY (table_name, constraint_name)"
    select_rows("SELECT table_name, constraint_name FROM #{FOREIGN_KEYS} ORDER BY 1, 2").each do |table, name|
      execute "ALTER TABLE #{quote_table_name(table)} DROP CONSTRAINT #{quote_column_name(name)}"
    end
  end

  def archive_cc_money_discount_codes
    execute <<~SQL
      CREATE TABLE #{CC_MONEY_CODES} AS
      SELECT id AS cc_money_id, discount_code_id, now() AS archived_at FROM cc_moneys WHERE discount_code_id IS NOT NULL
    SQL
    execute "ALTER TABLE #{CC_MONEY_CODES} ADD PRIMARY KEY (cc_money_id)"
    remove_index :cc_moneys, :discount_code_id
    remove_column :cc_moneys, :discount_code_id
  end

  def restore_cc_money_discount_codes
    add_column :cc_moneys, :discount_code_id, :integer
    add_index :cc_moneys, :discount_code_id
    execute <<~SQL
      UPDATE cc_moneys c SET discount_code_id = a.discount_code_id FROM #{CC_MONEY_CODES} a WHERE a.cc_money_id = c.id
    SQL
    execute "DROP TABLE #{CC_MONEY_CODES}"
  end

  def restore_foreign_keys
    # A key whose referenced row was deleted since fails here, naming the key, and the whole down rolls back.
    select_rows("SELECT table_name, constraint_name, definition FROM #{FOREIGN_KEYS} ORDER BY 1, 2").each do |table, name, definition|
      execute "ALTER TABLE #{quote_table_name(table)} ADD CONSTRAINT #{quote_column_name(name)} #{definition}"
    end
    execute "DROP TABLE #{FOREIGN_KEYS}"
  end
end
