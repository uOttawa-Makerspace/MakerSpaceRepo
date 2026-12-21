# frozen_string_literal: true

# A locker rental that is waiting for payment or active always has a locker, enforced by the database: a CHECK on
# locker_rentals. The model already refuses to save such a rental without one (LockerRental validates the locker's
# presence when the state reserves a locker); this stops any write that skips the validations. A rental under review
# or cancelled may have no locker.
#
# Rentals that break the rule are counted first and the migration stops naming their ids; it never changes or removes
# a rental (which locker one should hold is for staff to decide). The CHECK is added NOT VALID, then validated.
# `down` only drops the CHECK.
class RequireLockerOnReservingLockerRentals < ActiveRecord::Migration[8.1]
  CHECK_NAME = "locker_rentals_reserved_has_locker_check"
  CHECK = "state NOT IN ('await_payment', 'active') OR locker_id IS NOT NULL"

  def up
    refuse_rentals_without_locker
    unless check_constraint_exists?(:locker_rentals, name: CHECK_NAME)
      add_check_constraint :locker_rentals, CHECK, name: CHECK_NAME, validate: false
    end
    validate_check_constraint :locker_rentals, name: CHECK_NAME
  end

  def down
    remove_check_constraint :locker_rentals, name: CHECK_NAME, if_exists: true
  end

  private

  def refuse_rentals_without_locker
    ids = select_values("SELECT id FROM locker_rentals WHERE NOT (#{CHECK}) ORDER BY id")
    return if ids.empty?

    raise "#{ids.size} locker_rentals rows are waiting for payment or active without a locker " \
          "(ids #{ids.join(', ')}); assign a locker to each or cancel it, then run the migration again"
  end
end
