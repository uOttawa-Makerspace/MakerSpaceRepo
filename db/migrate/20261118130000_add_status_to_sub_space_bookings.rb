# frozen_string_literal: true

# Bookings keep their status in a string column, `sub_space_bookings.status` ('pending', 'approved' or 'declined',
# NOT NULL, default 'pending', held by the check `sub_space_bookings_status_check`), copied from the
# `booking_statuses` row each booking points at (Pending -> pending, Approved -> approved, Declined -> declined).
# Nothing is moved: `booking_status_id`, its foreign key, `booking_statuses`, `sub_space_booking_statuses` and
# `booking_status_reconciliations` stay as they are, and the app keeps writing `booking_status_id` beside `status`.
# The default lets code from before this column (an old container, or a rollback) still create bookings; the app
# reads such a booking by its status row (SubSpaceBooking.current_status).
#
# up counts first: if any booking has no status id, or points at a row other than the three, it stops with the
# counts and names and changes nothing.
#
# down drops only the new column and its check. It stops, changing nothing, while any booking's status differs
# from what its status row says, since that status would exist nowhere else.
class AddStatusToSubSpaceBookings < ActiveRecord::Migration[8.1]
  # The booking_statuses name each status is copied from (kept here, not read from the app, so the migration
  # runs the same whatever the app code becomes).
  STATUS_BY_NAME = { "Pending" => "pending", "Approved" => "approved", "Declined" => "declined" }.freeze
  CHECK = "sub_space_bookings_status_check"

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    refuse_unmapped_bookings
    add_column :sub_space_bookings, :status, :string, null: false, default: "pending"
    execute <<~SQL.squish
      UPDATE sub_space_bookings SET status = (CASE booking_statuses.name #{name_cases} END) FROM booking_statuses
      WHERE booking_statuses.id = sub_space_bookings.booking_status_id AND booking_statuses.name <> 'Pending'
    SQL
    add_check_constraint :sub_space_bookings, "status IN (#{quoted_statuses})", name: CHECK, validate: false
    validate_check_constraint :sub_space_bookings, name: CHECK
  end

  def down
    execute "SET LOCAL lock_timeout = '5s'"
    refuse_disagreeing_bookings
    remove_check_constraint :sub_space_bookings, name: CHECK
    remove_column :sub_space_bookings, :status
  end

  private

  # Names sort byte by byte (COLLATE "C"), so the message lists them in the same order on every
  # PostgreSQL build (glibc and musl order "(no status)" differently against letters).
  def refuse_unmapped_bookings
    rows = select_rows(<<~SQL.squish)
      SELECT COALESCE(booking_statuses.name, '(no status)'), count(*) FROM sub_space_bookings
      LEFT JOIN booking_statuses ON booking_statuses.id = sub_space_bookings.booking_status_id
      WHERE booking_statuses.name IS NULL OR booking_statuses.name NOT IN (#{quoted_names})
      GROUP BY 1 ORDER BY COALESCE(booking_statuses.name, '(no status)') COLLATE "C"
    SQL
    return if rows.empty?

    raise ActiveRecord::MigrationError,
          "Some bookings have a status other than Pending, Approved or Declined, so nothing was changed. Settle " \
          "them with the maintainers, then run the migration again: " \
          "#{rows.map { |name, count| "#{name} (#{count})" }.join(', ')}"
  end

  def refuse_disagreeing_bookings
    count = select_value(<<~SQL.squish).to_i
      SELECT count(*) FROM sub_space_bookings
      LEFT JOIN booking_statuses ON booking_statuses.id = sub_space_bookings.booking_status_id
      WHERE sub_space_bookings.status IS DISTINCT FROM (CASE booking_statuses.name #{name_cases} END)
    SQL
    return if count.zero?

    raise ActiveRecord::IrreversibleMigration,
          "Not going down: #{count} booking(s) have a status that differs from their booking_status_id, and that " \
          "status exists nowhere else. Settle them first (bin/rails bookings:status_check); nothing was changed."
  end

  def quoted_names = STATUS_BY_NAME.keys.map { |name| connection.quote(name) }.join(", ")

  def quoted_statuses = STATUS_BY_NAME.values.map { |status| connection.quote(status) }.join(", ")

  def name_cases
    STATUS_BY_NAME.map { |name, status| "WHEN #{connection.quote(name)} THEN #{connection.quote(status)}" }.join(" ")
  end
end
