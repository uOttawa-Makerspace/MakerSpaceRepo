# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Older project proposals hold the English-only project type 'Client Specific'. The form has offered the bilingual
# label 'Spécifique au client / Client Specific' for the same type since, so those proposals showed a different text
# and their edit form checked no type. This relabels them and stops the database accepting the old text.
#
# up copies each affected proposal's id and old value to archive.project_proposal_project_types (with archived_at),
# sets those proposals to the bilingual label (updated_at is left as it is: nobody edited them), then replaces the
# check project_proposals_project_type_check with one that no longer allows 'Client Specific'. The new check is
# added through ValueCheckGuard, so it stops, changing nothing, if any row still holds a value outside the list.
#
# down puts the old check back, then gives each archived proposal its old value and drops the record table. It
# stops, changing nothing, if an archived proposal holds another value than the bilingual label (it was edited
# since), naming the count, so no later edit is overwritten.
#
# The archive schema is the one 20261116200000 (ArchiveUnusedLegacyTables) created. db/schema.rb lists only the
# public schema, so the record table is not in it; see doc/maintenance.md.
class RelabelEnglishOnlyClientSpecificProjectType < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  OLD_LABEL = "Client Specific"
  LABEL = "Spécifique au client / Client Specific"
  RECORD = "archive.project_proposal_project_types"
  CHECKS = { project_proposals: { project_type: ["General", LABEL, "N/A | S/O"] } }.freeze
  OLD_CHECKS = { project_proposals: { project_type: ["General", LABEL, "N/A | S/O", OLD_LABEL] } }.freeze

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    execute <<~SQL.squish
      CREATE TABLE #{RECORD} AS
      SELECT id AS project_proposal_id, project_type, now() AS archived_at
      FROM project_proposals WHERE project_type = #{quote(OLD_LABEL)} ORDER BY id
    SQL
    execute "ALTER TABLE #{RECORD} ADD PRIMARY KEY (project_proposal_id)"
    relabeled = exec_update(<<~SQL.squish)
      UPDATE project_proposals p SET project_type = #{quote(LABEL)}
      FROM #{RECORD} a WHERE a.project_proposal_id = p.id
    SQL
    say "relabeled: #{relabeled}"
    replace_check(CHECKS)
  end

  def down
    execute "SET LOCAL lock_timeout = '5s'"
    refuse_if_edited_since!
    replace_check(OLD_CHECKS)
    execute <<~SQL.squish
      UPDATE project_proposals p SET project_type = a.project_type
      FROM #{RECORD} a WHERE a.project_proposal_id = p.id
    SQL
    execute "DROP TABLE #{RECORD}"
  end

  private

  def quote(value) = connection.quote(value)

  def replace_check(checks)
    remove_value_checks(checks)
    add_value_checks(checks)
  end

  def refuse_if_edited_since!
    edited = select_value(<<~SQL.squish).to_i
      SELECT COUNT(*) FROM #{RECORD} a JOIN project_proposals p ON p.id = a.project_proposal_id
      WHERE p.project_type IS DISTINCT FROM #{quote(LABEL)}
    SQL
    return if edited.zero?

    raise "#{edited} relabeled project proposal(s) hold another project type since, so nothing was restored"
  end
end
