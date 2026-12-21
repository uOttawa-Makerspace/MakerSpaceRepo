# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Older booking access requests hold the retired identity 'Regular', which the request form no longer offers. Staff
# already approve such a request as 'Other' (UserBookingApproval#approve!), so they get 'Other'. Requests with no
# identity stay as they are: the app allows that for requests saved before identities were required.
#
# up copies each affected request's id and old identity to archive.user_booking_approval_identities (with
# archived_at), sets those requests to 'Other' (updated_at is left as it is: nobody edited them), then adds the check
# user_booking_approvals_identity_check holding the column to the identities the form offers (NULL passes). The
# check is added through ValueCheckGuard, so it stops, changing nothing, if any row holds another value.
#
# down drops the check, gives each archived request its old identity back and drops the record table. It stops,
# changing nothing, if an archived request holds another identity than 'Other' (it was edited since), naming the
# count, so no later edit is overwritten.
#
# The archive schema is the one 20261116200000 (ArchiveUnusedLegacyTables) created. db/schema.rb lists only the
# public schema, so the record table is not in it; see doc/maintenance.md.
class RelabelRegularBookingApprovalIdentity < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  OLD_IDENTITY = "Regular"
  IDENTITY = "Other"
  RECORD = "archive.user_booking_approval_identities"
  CHECKS = { user_booking_approvals: { identity: %w[JMTS Staff GNG Other] } }.freeze

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    execute <<~SQL.squish
      CREATE TABLE #{RECORD} AS
      SELECT id AS user_booking_approval_id, identity, now() AS archived_at
      FROM user_booking_approvals WHERE identity = #{quote(OLD_IDENTITY)} ORDER BY id
    SQL
    execute "ALTER TABLE #{RECORD} ADD PRIMARY KEY (user_booking_approval_id)"
    relabeled = exec_update(<<~SQL.squish)
      UPDATE user_booking_approvals u SET identity = #{quote(IDENTITY)}
      FROM #{RECORD} a WHERE a.user_booking_approval_id = u.id
    SQL
    say "relabeled: #{relabeled}"
    add_value_checks(CHECKS)
  end

  def down
    execute "SET LOCAL lock_timeout = '5s'"
    refuse_if_edited_since!
    remove_value_checks(CHECKS)
    execute <<~SQL.squish
      UPDATE user_booking_approvals u SET identity = a.identity
      FROM #{RECORD} a WHERE a.user_booking_approval_id = u.id
    SQL
    execute "DROP TABLE #{RECORD}"
  end

  private

  def quote(value) = connection.quote(value)

  def refuse_if_edited_since!
    edited = select_value(<<~SQL.squish).to_i
      SELECT COUNT(*) FROM #{RECORD} a JOIN user_booking_approvals u ON u.id = a.user_booking_approval_id
      WHERE u.identity IS DISTINCT FROM #{quote(IDENTITY)}
    SQL
    return if edited.zero?

    raise "#{edited} relabeled booking access request(s) hold another identity since, so nothing was restored"
  end
end
