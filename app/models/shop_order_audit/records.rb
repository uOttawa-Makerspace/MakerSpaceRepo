# frozen_string_literal: true

class ShopOrderAudit
  # What the app recorded for one kind of a paid Shopify order (ShopOrderAudit). #check answers an Outcome: the rule
  # that found the app's record, or what the order points at and why nothing counts, with ids only.
  #
  #   membership  referenced (the order's makerepo metafield): that membership is paid, or was paid and then revoked.
  #               Without a reference: one paid (or revoked) membership of the customer's account per line item, of the
  #               tier the line names, made no more than one term of that tier before `since`, that no referenced
  #               order names.
  #               Rows are paired one to one with the order closest in time to their created_at over the whole run
  #               (Pairing). This match is by user and tier only, so an unrecorded order can still be paired with
  #               a membership granted by hand in the same period.
  #   locker      a locker payment row carries the order id. A rental that has payment rows, none for this order, is
  #               not recorded; only a rental with no payment rows at all (legacy) counts by its paid_at.
  #   cc_money    one CC row per CC line item (10 CC per unit) for the buyer (their account or their purchase email),
  #               made from CC_BEFORE before the order to CC_AFTER after it, paired one to one, closest in time first.
  #               A best-effort match: cc_moneys rows carry no Shopify order id.
  #   job_order   the job order its marker tag names was ever Paid or Picked-Up (its status history).
  #
  # The references come from the order's own makerepo metafields, which is also what the inbox looks up for a
  # delivery that names no draft order; each line names where its reference came from.
  class Records
    RECORDED_MEMBERSHIP = %w[paid revoked].freeze
    CC_BEFORE = 1.day
    CC_AFTER = 7.days

    # `rule` and `record` (what it was paired with, by id) when recorded; `missing` when not.
    Outcome = Data.define(:rule, :record, :missing)

    # One listed order: its PaymentEvent read by the inbox's rules, and the parts the checks read.
    class AuditedOrder
      attr_reader :hook

      def initialize(hook)
        @hook = hook
        @event = Payments::ShopifyAdapter::Order.new(hook, topic: "orders/paid").event
      end

      def id = Payments::ShopifyAdapter::Order.order_id(hook)
      def name = hook["name"]
      def kinds = @event.kinds
      def amount = @event.amount
      def paid_at = @event.paid_at
      def email = hook.dig("customer", "email").presence
      def line_items = Array.wrap(hook["line_items"])
      def reference(kind) = @event.references.find { |r| r.kind == kind }

      # The value of the makerepo metafield `key` (nil for no key), as the inbox reads it from a payload.
      def metafield(key)
        field = key && Array(hook["metafields"]).find { |m| m["namespace"] == "makerepo" && m["key"] == key }
        field&.[]("value").presence
      end

      # The membership its makerepo metafield names, for a membership order.
      def membership_reference
        metafield(ShopOrderApplier::MembershipHandler.metafield_key(hook)) if kinds.include?("membership")
      end

      # The status of the inbox row of this order, "none" when the order was never stored.
      def inbox_status
        ProcessedOrder.where(provider: ShopOrderApplier::PROVIDER, provider_ref: id).pick(:status) || "none"
      end
    end

    # Pairs claims with rows one to one: [claim, row id, distance] triples, the closest first (ties by row id, then
    # claim), each claim and each row used once. Returns { claim => row id }.
    module Pairing
      module_function

      def assign(triples)
        taken = Set.new
        triples.sort_by { |claim, row, distance| [distance, row, claim.to_s] }
               .each_with_object({}) do |(claim, row, _), claims|
          next if claims.key?(claim) || taken.include?(row)

          claims[claim] = row
          taken << row
        end
      end
    end

    def initialize(orders, since:)
      @customers = {}
      @referenced = orders.filter_map(&:membership_reference).map(&:to_i)
      @since = since.to_date.in_time_zone
      @membership_claims = Pairing.assign(orders.flat_map { |order| membership_triples(order) })
      @cc_claims = Pairing.assign(orders.flat_map { |order| cc_triples(order) })
    end

    def check(kind, order) = public_send(kind, order)

    def membership(order)
      return unrecorded("no line items") if order.line_items.empty?

      ref = order.membership_reference
      ref ? referenced_membership(ref) : membership_by_email(order)
    end

    def locker(order)
      payment = LockerPayment.where(shopify_order_id: order.id).pick(:id)
      return recorded(:payment_row, "locker payment #{payment}") if payment

      ref, source = locker_reference(order)
      return unrecorded("no locker rental reference") unless ref

      rental = LockerRental.find_by(id: ref)
      return unrecorded("locker rental #{ref} (not found; reference from #{source})") unless rental

      rental_outcome(rental, source)
    end

    def cc_money(order)
      return unrecorded("no customer email") unless order.email

      unmatched = cc_lines(order).reject { |index, _cc| @cc_claims.key?([order.id, index]) }.map(&:last)
      return recorded(:cc_row, "CC rows #{cc_claimed(order).join(', ')}") if unmatched.empty?

      user = customer(order)
      unrecorded("#{user ? "user #{user.id}" : 'buyer without an account'}: no CC row of #{unmatched.join(', ')}")
    end

    def job_order(order)
      id = order.reference("job_order").record_id
      return unrecorded("no job order marker") unless id

      job_order = JobOrder.find_by(id: id)
      return unrecorded("job order #{id} (not found)") unless job_order
      paid_row = job_order.job_order_statuses.where(job_status: [JobStatus.paid, JobStatus.picked_up]).pick(:id)
      return recorded(:paid_status_history, "job order #{id}, status row #{paid_row}") if paid_row

      unrecorded("job order #{id} (never Paid; now #{job_order.latest_status&.job_status&.name || 'no status'})")
    end

    private

    def recorded(rule, record) = Outcome.new(rule: rule, record: record, missing: nil)
    def unrecorded(text) = Outcome.new(rule: nil, record: nil, missing: text)

    # The row ids paired with the order's lines, in line order.
    def cc_claimed(order) = cc_lines(order).map { |index, _cc| @cc_claims[[order.id, index]] }

    def customer(order)
      return @customers[order.email] if @customers.key?(order.email)

      @customers[order.email] = User.find_by(email: order.email)
    end

    # ---- memberships

    def referenced_membership(ref)
      membership = Membership.find_by(id: ref)
      return unrecorded("membership #{ref} (not found; reference from the order metafield)") unless membership
      if RECORDED_MEMBERSHIP.include?(membership.status)
        return recorded(:membership_reference, "membership #{membership.id} (#{membership.status})")
      end

      unrecorded("membership #{membership.id} (#{membership.status}; reference from the order metafield)")
    end

    def membership_by_email(order)
      return unrecorded("no reference on the order, no customer email") unless order.email

      user = customer(order)
      return unrecorded("no reference on the order, customer has no account") unless user

      tier_lines_outcome(order, user, membership_lines(order))
    end

    # Recorded when every tier line of the order was paired with a membership.
    def tier_lines_outcome(order, user, tiers)
      return unrecorded("no reference on the order, user #{user.id}, no line item names a tier") if tiers.empty?

      unmatched = tiers.reject { |index, _tier| @membership_claims.key?([order.id, index]) }.map(&:last)
      if unmatched.empty?
        ids = tiers.map { |index, _tier| @membership_claims[[order.id, index]] }
        return recorded(:membership_of_tier, "membership #{ids.join(', ')}")
      end

      unrecorded("no reference on the order, user #{user.id}, no unpaired paid membership of tier " \
                 "#{unmatched.map(&:id).uniq.join(', ')}")
    end

    # [[line index, tier], ...] of the line items that name a tier.
    def membership_lines(order)
      order.line_items.each_with_index.filter_map do |item, index|
        tier = ShopOrderApplier::MembershipHandler.tier_named(item)
        [index, tier] if tier
      end
    end

    # The candidate rows of an order matched by its buyer: every paid membership of the line's tier, made no more than
    # one term before `since` (oldest_pairable), that no referenced order names, at its distance in time from the order.
    def membership_triples(order)
      return [] unless order.kinds.include?("membership") && order.membership_reference.nil? && order.email

      user = customer(order)
      return [] unless user

      membership_lines(order).flat_map do |index, tier|
        Membership.where(user_id: user.id, membership_tier_id: tier.id, status: RECORDED_MEMBERSHIP)
                  .where.not(id: @referenced).where(created_at: oldest_pairable(tier)..).pluck(:id, :created_at)
                  .map { |id, at| [[order.id, index], id, (at - order.paid_at).abs] }
      end
    end

    # A membership made more than one term of its tier before the audit's start is an older purchase, never paid by
    # an order of this run (a checkout made shortly before `since` and paid later still pairs).
    def oldest_pairable(tier) = @since - tier.duration.days

    # ---- lockers

    def locker_reference(order)
      metafield = order.metafield(ShopOrderApplier::LockerHandler.metafield_key(order.hook))
      return [metafield, "the order metafield"] if metafield

      marker = order.reference("locker").record_id
      [marker, "the marker tag"] if marker
    end

    def rental_outcome(rental, source)
      if LockerPayment.exists?(locker_rental_id: rental.id)
        return unrecorded("locker rental #{rental.id} (payment rows for other orders only; reference from #{source})")
      end
      return recorded(:rental_paid_at, "locker rental #{rental.id} (no payment rows)") if rental.paid_at

      unrecorded("locker rental #{rental.id} (no payment row, no paid_at; reference from #{source})")
    end

    # ---- CC Money

    # [[line index, cc], ...] of the CC line items.
    def cc_lines(order)
      order.line_items.each_with_index.filter_map do |item, index|
        [index, 10 * item["quantity"].to_i] if Payments::ShopifyAdapter::Order.cc_item?(item)
      end
    end

    def cc_triples(order)
      return [] unless order.kinds.include?("cc_money") && order.email

      rows = cc_rows(order, customer(order)).pluck(:id, :cc, :created_at)
      cc_lines(order).flat_map do |index, cc|
        rows.select { |_id, row_cc, _at| row_cc == cc }.map { |id, _cc, at| [[order.id, index], id, (at - order.paid_at).abs] }
      end
    end

    # Purchased CC rows (no task, project, shop order or discount code) of the buyer in the order's window.
    def cc_rows(order, user)
      window = CcMoney.where(volunteer_task_id: nil, proficient_project_id: nil, order_id: nil, discount_code_id: nil,
                             created_at: (order.paid_at - CC_BEFORE)..(order.paid_at + CC_AFTER))
      by_email = window.where(purchaser_email: order.email.strip.downcase)
      user ? window.where(user_id: user.id).or(by_email) : by_email
    end
  end
end
