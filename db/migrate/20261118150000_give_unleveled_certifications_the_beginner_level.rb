# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# A few older certifications have no level, though the model requires one: the profile showed them as "Newbie" and
# they did not count as the Beginner certification their training session granted. Each of them came from a Beginner
# # session or none, so they get the Beginner level. The column then becomes NOT NULL and gets a check holding it to
# the three levels the model allows, so a certification always has one of them.
#
# up copies each affected certification's id and old level to archive.certification_levels (with archived_at), sets
# those certifications to 'Beginner' (updated_at is left as it is: nobody edited them), makes the column NOT NULL
# and adds the check certifications_level_check through ValueCheckGuard, so it stops, changing nothing, if any row
# holds another level.
#
# down drops the check, makes the column nullable again, gives each archived certification its old level back and
# drops the record table. It stops, changing nothing, if an archived certification holds another level than
# 'Beginner' (it was edited since), naming the count, so no later edit is overwritten.
#
# The archive schema is the one 20261116200000 (ArchiveUnusedLegacyTables) created. db/schema.rb lists only the
# public schema, so the record table is not in it; see doc/maintenance.md.
class GiveUnleveledCertificationsTheBeginnerLevel < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  LEVEL = "Beginner"
  RECORD = "archive.certification_levels"
  CHECKS = { certifications: { level: %w[Beginner Intermediate Advanced] } }.freeze

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    execute <<~SQL.squish
      CREATE TABLE #{RECORD} AS
      SELECT id AS certification_id, level, now() AS archived_at
      FROM certifications WHERE level IS NULL ORDER BY id
    SQL
    execute "ALTER TABLE #{RECORD} ADD PRIMARY KEY (certification_id)"
    relabeled = exec_update(<<~SQL.squish)
      UPDATE certifications c SET level = #{quote(LEVEL)}
      FROM #{RECORD} a WHERE a.certification_id = c.id
    SQL
    say "relabeled: #{relabeled}"
    change_column_null :certifications, :level, false
    add_value_checks(CHECKS)
  end

  def down
    execute "SET LOCAL lock_timeout = '5s'"
    refuse_if_edited_since!
    remove_value_checks(CHECKS)
    change_column_null :certifications, :level, true
    execute <<~SQL.squish
      UPDATE certifications c SET level = a.level
      FROM #{RECORD} a WHERE a.certification_id = c.id
    SQL
    execute "DROP TABLE #{RECORD}"
  end

  private

  def quote(value) = connection.quote(value)

  def refuse_if_edited_since!
    edited = select_value(<<~SQL.squish).to_i
      SELECT COUNT(*) FROM #{RECORD} a JOIN certifications c ON c.id = a.certification_id
      WHERE c.level IS DISTINCT FROM #{quote(LEVEL)}
    SQL
    return if edited.zero?

    raise "#{edited} relabeled certification(s) hold another level since, so nothing was restored"
  end
end
