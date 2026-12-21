# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Holds the locker, shop order item and job order columns to the values the app writes, with a database check on
# each (ValueCheckGuard: counts first and stops, changing nothing, if a row holds another value). No row is
# changed. `down` only drops the checks.
class AddValueChecksToLockerAndOrderColumns < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  CHECKS = {
    locker_rentals: { state: %w[reviewing await_payment active cancelled], requested_as: %w[staff student general] },
    lockers: { audience: %w[general staff gng] },
    order_items: { status: ["In progress", "Waiting for approval", "Awarded", "Revoked"] },
    job_order_statuses: { reason: %w[owner_change invoice_mismatch] },
    # The integers of the JobServiceGroup text_field enum (false, true, option).
    job_service_groups: { text_field: [0, 1, 2] }
  }.freeze

  def up = add_value_checks(CHECKS)

  def down = remove_value_checks(CHECKS)
end
