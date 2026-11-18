# frozen_string_literal: true

# Finds and settles bookings whose `status` disagrees with their booking_statuses row. While the two are written
# together that never happens; code from before the status column (an old container during a deploy, or an image
# put back after a rollback) writes only the row. Settling never moves a booking backwards, following
# SubSpaceBooking.current_status:
# - status pending, row approved or declined: settled, `status` takes the row's decision;
# - status approved or declined, row pending: kept, `status` holds the later decision and is what the app reads;
# - approved against declined: a conflict, only listed, for a person to settle.
# Read by `bin/rails bookings:status_check`; see doc/maintenance.md.
class SubSpaceBooking::StatusCheck
  # The record of each settled status (sub_space_booking_status_settlements): never changed or deleted by the app.
  class Settlement < ApplicationRecord
    self.table_name = "sub_space_booking_status_settlements"
  end

  # [[booking id, status, status of its booking_statuses row, :settle | :kept | :conflict], ...] by id, for every
  # booking whose row stands for one of the three statuses and disagrees with `status`. Reads only.
  def self.mismatches(scope = SubSpaceBooking.all)
    scope.where.not(booking_status_id: nil).order(:id).pluck(:id, :status, :booking_status_id)
         .filter_map do |id, status, booking_status_id|
           row_status = BookingStatus.status_for_id(booking_status_id)
           [id, status, row_status, outcome(status, row_status)] if row_status && row_status != status
         end
  end

  # Copies the row's decision into `status` for each booking listed as :settle, recording the change (booking,
  # old status, new status, time) before the booking row is updated, in one transaction with the bookings locked
  # and re-read, so nothing changes without its record. The booking's updated_at is left alone. Returns
  # [[booking id, old status, new status], ...]; a second run settles nothing.
  def self.settle!
    SubSpaceBooking.transaction do
      ids = mismatches.filter_map { |id, *, outcome| id if outcome == :settle }
      settled = mismatches(SubSpaceBooking.where(id: ids).lock).select { |*, outcome| outcome == :settle }
      settled.map { |id, old, new, _| settle_one(id, old, new) }
    end
  end

  def self.outcome(status, row_status)
    return :settle if status == "pending"

    row_status == "pending" ? :kept : :conflict
  end

  def self.settle_one(id, old_status, new_status)
    Settlement.create!(sub_space_booking_id: id, old_status: old_status, new_status: new_status,
                       settled_at: Time.current)
    SubSpaceBooking.where(id: id).update_all(status: new_status)
    [id, old_status, new_status]
  end
  private_class_method :outcome, :settle_one
end
