# frozen_string_literal: true

namespace :orders do
  desc "Read only: list shop orders whose order_status_id disagrees with their status column: rake orders:status_check"
  task status_check: :environment do
    rows = Order.status_mismatched.order(:id).pluck(:id, :status, "order_statuses.name")
    if rows.empty?
      puts "no shop order has an order_status_id that disagrees with its status"
    else
      rows.each { |id, status, name| puts "order #{id}: status #{status}, order_status #{name.inspect}" }
      abort "#{rows.size} shop order(s) disagree; nothing was changed"
    end
  end
end
