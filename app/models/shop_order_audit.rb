# frozen_string_literal: true

# A read-only check of the paid Shopify orders since a date against what the app recorded for them. Each order is read
# with the rules the webhook inbox applies by (Payments::ShopifyAdapter::Order: the kinds come from its tags and line
# items), and each tracked kind it is for (membership, locker, CC Money, job order) is looked up in the app
# (ShopOrderAudit::Records). It prints one line per kind of an order, with ids only (no email): what the order points
# at when the app has no record, else "recorded" and the id of the record it was paired with. It ends with a count per
# kind and per rule that found the record.
#
# The listing covers orders whose payment is paid or partially refunded. A cash order staff fulfilled without marking
# it paid (the inbox applies its locker part from orders/fulfilled) is not listed; the header says so.
#
# It writes nothing: the database is read inside while_preventing_writes, so a write raises instead of happening, and
# Shopify is only queried (Payments::ShopifyAdapter::PaidOrders). All orders are listed first, so the rows that can
# only be matched by buyer and time (memberships without a reference, CC Money) are paired with the closest order
# over the whole run. Between pages it waits as long as Shopify's cost answer says the next page needs. Running it
# twice prints the same lines for the same data.
class ShopOrderAudit
  DEFAULT_SINCE = Date.new(2025, 9, 1)
  # Shopify's order kinds, in the order the counts are printed.
  KINDS = Payments::Reference::KINDS
  CASH_GAP = "cash orders fulfilled without being marked paid are not listed; check those in Shopify"
  CC_NOTE = " (best-effort match, check by hand)"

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
    @counts = KINDS.index_with { Hash.new(0) }
  end

  # Prints the report and returns the counts: { kind => { checked:, unrecorded:, <rule>: n } }.
  def run
    @out.puts "paid and partially refunded orders processed since #{@since.to_date.iso8601} (#{CASH_GAP})"
    orders = ActiveRecord::Base.while_preventing_writes { audit_all }
    print_counts(orders)
    @counts
  end

  private

  def audit_all
    orders = listed_orders.map { |hook| Records::AuditedOrder.new(hook) }
    records = Records.new(orders, since: @since)
    orders.each { |order| audit(records, order) }
    orders
  end

  def listed_orders
    hooks = []
    cursor = nil
    loop do
      page = Payments::ShopifyAdapter::PaidOrders.page(since: @since, after: cursor)
      hooks.concat(page.orders)
      cursor = page.next_cursor
      break unless cursor

      @pause.call(page.wait) if page.wait.positive?
    end
    hooks
  end

  def audit(records, order)
    order.kinds.each do |kind|
      outcome = records.check(kind, order)
      @counts[kind][:checked] += 1
      @counts[kind][outcome.rule || :unrecorded] += 1
      outcome.missing ? report(order, kind, outcome.missing) : report_recorded(order, kind, outcome)
    end
  end

  def report(order, kind, missing)
    @out.puts "#{described(order, kind)}: #{missing}; inbox #{order.inbox_status}#{CC_NOTE if kind == 'cc_money'}"
  end

  # A recorded kind, with the id of what it was paired with, so a reader can check it.
  def report_recorded(order, kind, outcome)
    @out.puts "recorded #{described(order, kind)}: #{outcome.record} " \
              "(#{outcome.rule.to_s.tr('_', ' ')})#{CC_NOTE if kind == 'cc_money'}"
  end

  def described(order, kind)
    amount = order.amount ? format("%.2f", order.amount) : "no amount"
    "#{order.name} order #{order.id} #{kind} #{order.paid_at.to_date.iso8601} #{amount}"
  end

  def print_counts(orders)
    dates = orders.map { |o| o.paid_at.to_date }
    seen = dates.empty? ? "no orders listed" : "#{orders.size} orders listed, #{dates.min.iso8601} to #{dates.max.iso8601}"
    @out.puts "#{seen}:"
    @counts.each { |kind, n| @out.puts "  #{kind}: #{count_line(n)}" }
  end

  def count_line(counts)
    rules = counts.except(:checked, :unrecorded).map { |rule, n| "#{rule.to_s.tr('_', ' ')} #{n}" }
    line = "#{counts[:checked]} checked, #{counts[:unrecorded]} not recorded"
    rules.empty? ? line : "#{line}; recorded by #{rules.join(', ')}"
  end
end
