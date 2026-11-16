# frozen_string_literal: true

class ShopOrderAudit
  # What the app recorded for one kind of a paid Shopify order (ShopOrderAudit). #missing answers nil when the app has a
  # record of the payment, else what the order points at and why that does not count, with ids only:
  #
  #   membership  the membership its makerepo reference names is paid (or was paid and then revoked); without a
  #               reference, the customer's account holds a paid membership of a tier a line item names, made from an
  #               hour before the order on (what the inbox grants such an order).
  #   locker      a locker payment row carries the order id, or the rental it names (its makerepo reference, else its
  #               locker_rental marker tag) has a paid_at.
  #   cc_money    one CC row per CC line item (10 CC per unit) for the buyer (their account or their purchase email),
  #               made from an hour before the order to CC_WINDOW after it. A row counts for one order only.
  #   job_order   the job order its marker tag names is in a status where the money was taken (Paid or Picked-Up).
  class Records
    RECORDED_MEMBERSHIP = %w[paid revoked].freeze
    BEFORE = 1.hour
    CC_WINDOW = 2.days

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
      def reference(kind) = @event.references.find { |r| r.kind == kind }

      # The value of the makerepo metafield `key` (nil for no key), as the inbox reads it from a payload.
      def metafield(key)
        field = key && Array(hook["metafields"]).find { |m| m["namespace"] == "makerepo" && m["key"] == key }
        field&.[]("value").presence
      end

      # The status of the inbox row of this order, "none" when the order was never stored.
      def inbox_status
        ProcessedOrder.where(provider: ShopOrderApplier::PROVIDER, provider_ref: id).pick(:status) || "none"
      end
    end

    def initialize
      @used_cc_rows = []
    end

    def missing(kind, order) = public_send(kind, order)

    def membership(order)
      return "no line items" if order.hook["line_items"].blank?

      ref = order.metafield(ShopOrderApplier::MembershipHandler.metafield_key(order.hook))
      ref ? referenced_membership(ref) : membership_by_email(order)
    end

    def locker(order)
      return if LockerPayment.exists?(shopify_order_id: order.id)

      ref = order.metafield(ShopOrderApplier::LockerHandler.metafield_key(order.hook)) ||
            order.reference("locker").record_id
      return "no locker rental reference" if ref.blank?

      rental = LockerRental.find_by(id: ref)
      return "locker rental #{ref} (not found)" unless rental

      "locker rental #{rental.id} (no payment row, no paid_at)" unless rental.paid_at
    end

    def cc_money(order)
      return "no customer email" unless order.email

      user = customer(order)
      wanted = Payments::ShopifyAdapter::Order.cc_items(order.hook).map { |item| 10 * item["quantity"].to_i }
      unmatched = wanted.reject { |cc| claim_cc_row(order, user, cc) }
      return if unmatched.empty?

      "#{user ? "user #{user.id}" : 'buyer without an account'}: no CC row of #{unmatched.join(', ')}"
    end

    def job_order(order)
      id = order.reference("job_order").record_id
      return "no job order marker" unless id

      job_order = JobOrder.find_by(id: id)
      return "job order #{id} (not found)" unless job_order

      status = job_order.latest_status&.job_status
      "job order #{id} (#{status&.name || 'no status'})" unless JobOrder.money_taken_status?(status)
    end

    private

    def customer(order) = User.find_by(email: order.email)

    def referenced_membership(ref)
      membership = Membership.find_by(id: ref)
      return "membership #{ref} (not found)" unless membership

      "membership #{membership.id} (#{membership.status})" unless RECORDED_MEMBERSHIP.include?(membership.status)
    end

    def membership_by_email(order)
      return "no reference, no customer email" unless order.email

      user = customer(order)
      return "no reference, customer has no account" unless user

      tiers = Array.wrap(order.hook["line_items"]).filter_map { |item| ShopOrderApplier::MembershipHandler.tier_named(item) }
      return "no reference, user #{user.id}, no line item names a tier" if tiers.empty?
      return if granted?(user, tiers, order)

      "no reference, user #{user.id}, no paid membership of tier #{tiers.map(&:id).uniq.join(', ')} since the order"
    end

    def granted?(user, tiers, order)
      user.memberships.where(membership_tier: tiers, status: RECORDED_MEMBERSHIP)
          .exists?(["created_at >= ?", order.paid_at - BEFORE])
    end

    # Takes the oldest CC row of `cc` for the buyer in the order's window that no earlier order took.
    def claim_cc_row(order, user, cc)
      id = cc_rows(order, user).where(cc: cc).where.not(id: @used_cc_rows).order(:created_at, :id).pick(:id)
      id && @used_cc_rows << id
    end

    # Purchased CC rows (no task, project, shop order or discount code) of the buyer in the order's window.
    def cc_rows(order, user)
      window = CcMoney.where(volunteer_task_id: nil, proficient_project_id: nil, order_id: nil, discount_code_id: nil,
                             created_at: (order.paid_at - BEFORE)..(order.paid_at + CC_WINDOW))
      by_email = window.where(purchaser_email: order.email.strip.downcase)
      user ? window.where(user_id: user.id).or(by_email) : by_email
    end
  end
end
