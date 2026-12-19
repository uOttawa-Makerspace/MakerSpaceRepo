# frozen_string_literal: true

namespace :bookings do
  # Without an argument it only reads: it lists the bookings whose status disagrees with their booking_statuses
  # row, each with what [apply] would do (settle, kept or conflict), changes nothing, and exits non-zero while any
  # are listed. With [apply] it first settles the "settle" ones (status pending, row decided: status takes the
  # row's decision), recording each change first in sub_space_booking_status_settlements
  # (SubSpaceBooking::StatusCheck.settle!); "kept" (status holds the later decision) and "conflict" (approved
  # against declined) are never changed. It then lists what is left the same way. Calls no outside service. Safe
  # to run again. See doc/maintenance.md, "Deploy step: booking status as a string".
  desc "List bookings whose status disagrees with their booking status row; with [apply] give a pending status " \
       "the row's decision, recording each change: rake bookings:status_check[apply]"
  task :status_check, [:mode] => :environment do |_, args|
    abort "usage: rake bookings:status_check[apply]  (no argument only lists)" unless [nil, "", "apply"].include?(args[:mode])

    if args[:mode] == "apply"
      SubSpaceBooking::StatusCheck.settle!.each do |id, old, new|
        puts "booking #{id}: status #{old} -> #{new} (recorded in sub_space_booking_status_settlements)"
      end
    end

    rows = SubSpaceBooking::StatusCheck.mismatches
    abort_with_booking_mismatches(rows) if rows.any?
    puts "no booking has a status that disagrees with its booking status row"
  end

  def abort_with_booking_mismatches(rows)
    rows.each do |id, status, row_status, outcome|
      puts "booking #{id}: status #{status}, booking status row #{row_status}: #{outcome}"
    end
    abort "#{rows.size} booking(s) disagree and were not changed"
  end
end
