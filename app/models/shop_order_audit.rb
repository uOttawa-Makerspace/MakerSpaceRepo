# frozen_string_literal: true

# A read-only check of the paid Shopify orders since a date against what the app recorded for them. Each order is read
# with the rules the webhook inbox applies by (Payments::ShopifyAdapter::Order: the kinds come from its tags and line
# items), and each tracked kind it is for (membership, locker, CC Money, job order) is looked up in the app
# (ShopOrderAudit::Records). It prints one line per kind of an order the app has no record of, with ids only (no
# email), and ends with a count per kind.
#
# It writes nothing: the database is read inside while_preventing_writes, so a write raises instead of happening, and
# Shopify is only queried (Payments::ShopifyAdapter::PaidOrders). Between pages it waits as long as Shopify's cost
# answer says the next page needs. Running it twice prints the same lines for the same data.
class ShopOrderAudit
  DEFAULT_SINCE = Date.new(2025, 9, 1)
  # Shopify's order kinds, in the order the counts are printed.
  KINDS = Payments::Reference::KINDS

  def self.run(since: DEFAULT_SINCE, out: $stdout, pause: ->(seconds) { sleep(seconds) })
    new(since: since, out: out, pause: pause).run
  end

  # The date a "YYYY-MM-DD" argument names (DEFAULT_SINCE for none), nil for anything else.
  def self.since_from(text)
    return DEFAULT_SINCE if text.blank?

    Date.iso8601(text) if text.match?(/\A\d{4}-\d{2}-\d{2}\z/)
  rescue Date::Error
    nil
  end

  def initialize(since:, out:, pause:)
    @since = since
    @out = out
    @pause = pause
    @records = Records.new
    @counts = KINDS.index_with { { checked: 0, unrecorded: 0 } }
  end

  # Prints the report and returns the counts: { kind => { checked:, unrecorded: } }.
  def run
    ActiveRecord::Base.while_preventing_writes { each_order { |hook| audit(hook) } }
    print_counts
    @counts
  end

  private

  def each_order(&block)
    cursor = nil
    loop do
      page = Payments::ShopifyAdapter::PaidOrders.page(since: @since, after: cursor)
      page.orders.each(&block)
      cursor = page.next_cursor
      break unless cursor

      @pause.call(page.wait) if page.wait.positive?
    end
  end

  def audit(hook)
    order = Records::AuditedOrder.new(hook)
    order.kinds.each do |kind|
      @counts[kind][:checked] += 1
      missing = @records.missing(kind, order)
      report(order, kind, missing) if missing
    end
  end

  def report(order, kind, missing)
    @counts[kind][:unrecorded] += 1
    amount = order.amount ? format("%.2f", order.amount) : "no amount"
    @out.puts "#{order.name} order #{order.id} #{kind} #{order.paid_at.to_date.iso8601} #{amount}: " \
              "#{missing}; inbox #{order.inbox_status}"
  end

  def print_counts
    @out.puts "paid orders since #{@since.to_date.iso8601}:"
    @counts.each { |kind, n| @out.puts "  #{kind}: #{n[:checked]} checked, #{n[:unrecorded]} not recorded" }
  end
end
