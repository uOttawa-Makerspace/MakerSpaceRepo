# frozen_string_literal: true

namespace :lockers do
  desc 'Queue the expiry notice for the renters of rentals that expired in the last ' \
       'LockerRental::EXPIRY_NOTICE_WINDOW (each is marked notified when its mail is sent)'
  task notify_expired_rentals: :environment do
    puts 'Checking for expired locker rentals...'
    count = LockerRental.notify_expired_rentals!(log: method(:puts))
    puts "Done! Queued notices for #{count} expired rental(s)."
  end

  desc 'List the open locker drafts made before drafts carried a rental marker that no rental awaiting payment stores ' \
       '(changes nothing); ' \
       'rake lockers:untagged_drafts[apply] closes them after the list is approved. Exit 1 while any is unresolved, 2 skipped'
  task :untagged_drafts, [:mode] => :environment do |_task, args|
    abort 'usage: rake lockers:untagged_drafts[apply]  (no argument only lists)' unless [nil, '', 'apply'].include?(args[:mode])

    apply = args[:mode] == 'apply'
    cap = ENV['CONFIRM_MAX_DELETES']
    abort 'CONFIRM_MAX_DELETES must be a whole number' if cap && !cap.match?(/\A\d+\z/)

    report, sweep = LockerRental::UntaggedDraftSweep.run(apply: apply, **(cap ? { max_deletes: cap.to_i } : {}))
    if report.skipped
      puts 'skipped: another sweep is running'
      exit(2)
    end
    sweep.listed.each { |gid| puts "would close: #{gid}" }
    sweep.closed.each { |gid| puts "closed: #{gid}" }
    report.counts.each { |outcome, n| puts "#{outcome}: #{n}" }
    # The report, not a warning: Kernel#warn prints nothing when Ruby warnings are off (RUBYOPT=-W0).
    report.unresolved.each { |line| $stderr.puts "not resolved: #{line}" } # rubocop:disable Style/StderrPuts
    puts apply ? 'applied: listed drafts were closed' : 'nothing changed (add [apply] to close the listed drafts)'
    exit(1) unless report.ok?
  end
end
