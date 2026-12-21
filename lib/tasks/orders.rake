# frozen_string_literal: true

namespace :orders do
  desc "List shop orders whose order_status_id disagrees with their status column (read only): " \
       "rake orders:status_check; settle as completed each order either column says is completed, recording each " \
       "change in archive.order_status_settlements (never reopens one): rake orders:status_check[apply]"
  task :status_check, [:mode] => :environment do |_task, args|
    if args[:mode] == "apply"
      Order.settle_mismatched_statuses!.each do |id, old_status, old_row_id|
        puts "order #{id}: status #{old_status}, order_status_id #{old_row_id.inspect} -> completed " \
             "(recorded in archive.order_status_settlements)"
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
