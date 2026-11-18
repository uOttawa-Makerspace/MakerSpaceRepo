# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Adds `sub_space_bookings.status` (pending, approved or declined), copied from each booking's status row in
# `booking_statuses`. Nothing is moved: `booking_status_id`, its foreign key, `booking_statuses`,
# `sub_space_booking_statuses` and `booking_status_reconciliations` stay as they are, and the app keeps writing
# `booking_status_id` beside the new column.
#
# Before adding anything it stops, changing nothing, if a booking has no status id or a status whose name is not
# Pending, Approved or Declined, and lists those bookings. Then it adds the column, copies every row, makes the
# column NOT NULL and adds the check `sub_space_bookings_status_check` (counted first by ValueCheckGuard). `down`
# drops only the check and the new column, which restores the table exactly.
class AddStatusToSubSpaceBookings < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  # The booking_statuses name each status is copied from (kept here, not read from the app, so the migration
  # runs the same whatever the app code becomes).
  STATUSES = { "Pending" => "pending", "Approved" => "approved", "Declined" => "declined" }.freeze
  CHECKS = { sub_space_bookings: { status: STATUSES.values } }.freeze

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    raise_on_unmapped_bookings
    add_column :sub_space_bookings, :status, :string
    execute <<~SQL.squish
      UPDATE sub_space_bookings b SET status = #{status_case('s.name')}
      FROM booking_statuses s WHERE s.id = b.booking_status_id
    SQL
    change_column_null :sub_space_bookings, :status, false
    add_value_checks(CHECKS)
  end

  def down
    remove_value_checks(CHECKS)
    remove_column :sub_space_bookings, :status
  end

  private

  def status_case(expression)
    "CASE #{expression} #{STATUSES.map { |name, status| "WHEN #{quote(name)} THEN #{quote(status)}" }.join(' ')} END"
  end

  def raise_on_unmapped_bookings
    rows = select_rows(<<~SQL.squish)
      SELECT b.id, s.name FROM sub_space_bookings b LEFT JOIN booking_statuses s ON s.id = b.booking_status_id
      WHERE #{status_case('s.name')} IS NULL ORDER BY b.id
    SQL
    return if rows.empty?

    listed = rows.map { |id, name| "#{id} (#{name.inspect})" }.join(", ")
    raise "Cannot copy booking statuses: #{rows.size} booking(s) have no status or one other than " \
          "Pending, Approved or Declined (#{listed}); nothing was changed"
  end
end
