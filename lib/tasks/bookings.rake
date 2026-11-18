# frozen_string_literal: true

namespace :bookings do
  # Without an argument it only reads: it lists the bookings whose status disagrees with their booking_statuses row,
  # each with what [apply] does to it, and changes nothing. With [apply] it settles the ones listed "settle" (status
  # pending, row decided: status takes the row's decision), recording each change first in
  # sub_space_booking_status_settlements (SubSpaceBooking::StatusCheck.settle!). "kept" (status holds the later
  # decision) and "conflict" (approved against declined) are never changed. Calls no outside service. Safe to run
  # again. See doc/maintenance.md, "Deploy step: booking status as a string".
  desc "List bookings whose status disagrees with their booking status row; with [apply] give a pending status " \
       "the row's decision, recording each change: rake bookings:status_check[apply]"
  task :status_check, [:mode] => :environment do |_, args|
    abort "usage: rake bookings:status_check[apply]  (no argument only lists)" unless [nil, "", "apply"].include?(args[:mode])

    rows = SubSpaceBooking::StatusCheck.mismatches
    rows.each do |id, status, row_status, outcome|
      puts "booking #{id}: status #{status}, booking status row #{row_status}: #{outcome}"
    end
    puts "#{rows.size} booking(s) whose status disagrees with their booking status row"
    next unless args[:mode] == "apply"

    settled = SubSpaceBooking::StatusCheck.settle!
    settled.each { |id, old, new| puts "booking #{id}: status #{old} -> #{new} (recorded)" }
    puts "#{settled.size} booking(s) settled"
  end
end
