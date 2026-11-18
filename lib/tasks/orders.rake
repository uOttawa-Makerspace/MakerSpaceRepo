# frozen_string_literal: true

namespace :orders do
  desc "List shop orders whose order_status_id disagrees with their status column (read only): " \
       "rake orders:status_check; copy the order_status_id value into status, recording each change in " \
       "archive.order_status_settlements: rake orders:status_check[apply]"
  task :status_check, [:mode] => :environment do |_task, args|
    if args[:mode] == "apply"
      Order.settle_mismatched_statuses!.each do |id, old, to|
        puts "order #{id}: status #{old} -> #{to} (recorded in archive.order_status_settlements)"
      end
    end

    rows = Order.status_mismatched.order(:id).pluck(:id, :status, "order_statuses.name")
    abort_with_mismatches(rows) if rows.any?
    puts "no shop order has an order_status_id that disagrees with its status"
  end

  def abort_with_mismatches(rows)
    rows.each { |id, status, name| puts "order #{id}: status #{status}, order_status #{name.inspect}" }
    abort "#{rows.size} shop order(s) disagree and were not changed"
  end
end
