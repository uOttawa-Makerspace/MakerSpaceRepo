# frozen_string_literal: true

# Archives the file attachment rows held by job orders themselves. Since the 2025 move to tasks every such row
# is a duplicate: the same stored file, under the same name (user_files or staff_files), is attached to a task
# of the same order, and the order page lists it there. The rows are copied to archive.job_order_file_attachments
# (every column, ids kept, with archived_at), then removed from active_storage_attachments. No blob is purged:
# each one stays attached to its task.
#
# Before anything changes, the migration checks that every order-level row has its blob and name on a task of
# its order, and stops naming the counts if one does not, so a file that is shown only at the order level is
# never hidden.
#
# down puts every archived row back with its own id and drops the record table. It stops, changing nothing, if
# an archived row's order or blob no longer exists, naming the counts; no row is skipped.
#
# The archive schema is the one 20261116200000 (ArchiveUnusedLegacyTables) created. db/schema.rb lists only the
# public schema, so the record table is not in it; see doc/maintenance.md.
class ArchiveDuplicateJobOrderFileAttachments < ActiveRecord::Migration[8.1]
  ARCHIVE = "archive.job_order_file_attachments"
  COLUMNS = "id, blob_id, created_at, name, record_id, record_type"

  ORDER_ROWS = "SELECT a.* FROM active_storage_attachments a WHERE a.record_type = 'JobOrder'"

  NOT_ON_A_TASK = <<~SQL.squish
    SELECT COUNT(*) FROM active_storage_attachments a
    WHERE a.record_type = 'JobOrder' AND NOT EXISTS (
      SELECT 1 FROM job_tasks t
      JOIN active_storage_attachments b ON b.record_type = 'JobTask' AND b.record_id = t.id
       AND b.blob_id = a.blob_id AND b.name = a.name
      WHERE t.job_order_id = a.record_id)
  SQL

  RESTORE_BLOCKERS = {
    "archived rows whose job order no longer exists" =>
      "SELECT COUNT(*) FROM #{ARCHIVE} x WHERE NOT EXISTS (SELECT 1 FROM job_orders o WHERE o.id = x.record_id)",
    "archived rows whose blob no longer exists" =>
      "SELECT COUNT(*) FROM #{ARCHIVE} x WHERE NOT EXISTS (SELECT 1 FROM active_storage_blobs b WHERE b.id = x.blob_id)"
  }.freeze

  # The delete takes row locks on active_storage_attachments, which every file upload writes; a lock wait longer
  # than this fails the migration, which rolls back whole, instead of queueing uploads behind it.
  LOCK_TIMEOUT = "SET LOCAL lock_timeout = '5s'"

  def up
    execute LOCK_TIMEOUT
    check_every_row_is_on_a_task!
    execute "CREATE TABLE #{ARCHIVE} AS SELECT o.*, now() AS archived_at FROM (#{ORDER_ROWS}) o ORDER BY o.id"
    execute "ALTER TABLE #{ARCHIVE} ADD PRIMARY KEY (id)"
    execute "DELETE FROM active_storage_attachments a USING #{ARCHIVE} x WHERE a.id = x.id"
    say "order-level file attachment rows archived: #{select_value("SELECT COUNT(*) FROM #{ARCHIVE}")}"
  end

  def down
    execute LOCK_TIMEOUT
    check_every_row_can_be_restored!
    execute "INSERT INTO active_storage_attachments (#{COLUMNS}) SELECT #{COLUMNS} FROM #{ARCHIVE} ORDER BY id"
    execute "DROP TABLE #{ARCHIVE}"
  end

  private

  def check_every_row_is_on_a_task!
    missing = select_value(NOT_ON_A_TASK).to_i
    return if missing.zero?

    total = select_value("SELECT COUNT(*) FROM (#{ORDER_ROWS}) o").to_i
    raise "#{missing} of #{total} order-level file attachment rows have no copy on a task of their order " \
          "(same blob and name), so nothing was archived"
  end

  def check_every_row_can_be_restored!
    failing = RESTORE_BLOCKERS.filter_map do |what, sql|
      count = select_value(sql).to_i
      "#{what}: #{count}" if count.positive?
    end
    return if failing.empty?

    raise "Archived order-level file attachment rows cannot all be restored, so nothing was restored: " \
          "#{failing.join('; ')}"
  end
end
