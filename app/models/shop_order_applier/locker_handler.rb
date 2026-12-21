# frozen_string_literal: true

class ShopOrderApplier
  # The locker payment of an order: paid by card (orders/paid) or in cash (orders/fulfilled).
  class LockerHandler < Handler
    def self.takes_cash? = true
    def self.metafield_key(_hook) = "locker_db_reference"

    def call
      return if left_unapplied? # the refused lookup is reported once (report_lookup_rejection)
      return report_without_reference if reference.blank?

      rental = LockerRental.find_by(id: reference)
      rental ? record_payment(rental) : report_unknown_rental
    end

    private

    # A locker-tagged order that names no locker rental at all: nothing to apply, and not to be lost silently
    # either (staff reconcile it from the report).
    def report_without_reference
      applier.report_problem(
        LockerOrderWithoutReference.new("locker order #{plan.id} carries no locker_db_reference"),
        context: { shopify_order_id: plan.id }
      )
    end

    def report_unknown_rental
      applier.report_problem(
        UnknownLockerRental.new("locker order #{plan.id} references unknown locker rental #{reference}"),
        context: { locker_rental_id: reference.to_s, shopify_order_id: plan.id }
      )
    end

    # amount = the locker line only (nil when it cannot be told); order_total = the whole order. A malformed
    # or out-of-range figure is stored as nil and never fails the order; record_payment reports it (ids only)
    # after its commit, and only when the payment row is really new, so a replayed delivery does not report it again.
    # A new cash payment of an order whose voided cancellation was applied first (it found no payment to reverse then)
    # is reversed now, the way the cancellation would have (LockerCancellationHandler#reverse).
    def record_payment(rental)
      problems = []
      amounts = money(rental, problems)
      payment = rental.record_payment(shopify_order_id: plan.id, paid_at: plan.event.paid_at, **amounts,
                                      currency: hook["currency"].presence&.to_s&.first(8), malformed_amounts: problems,
                                      draft_gid: paid_draft_gid(rental))
      reverse_if_voided_first(payment)
    end

    def reverse_if_voided_first(payment)
      return unless payment && plan.event.cash
      return unless ProcessedOrder.voided_cancellation_applied?(provider: PROVIDER, order_id: plan.id)

      LockerCancellationHandler.new(applier, plan).reverse(payment)
    end

    # The draft order the order was paid through: the draft of the rental's checkout that the order's checkout tag
    # names (an order made from a draft carries the draft's tags, and the order body Shopify sends names no draft),
    # else the draft the payload names (draft_order_id); nil when neither names one of them.
    def paid_draft_gid(rental) = tagged_checkout_draft_gid(rental) || named_draft_gid

    # The checkout tag is read from this environment's tags only (Payments::ShopifyAdapter::Order). The handler runs
    # only for an event that names a locker reference (Handler.applies_to?).
    def tagged_checkout_draft_gid(rental)
      checkout_id = plan.event.references.find { |ref| ref.kind == self.class.kind }.checkout_id
      checkout_id && rental.checkout_draft_id_of(checkout_id)
    end

    def named_draft_gid
      id = hook["draft_order_id"].to_s
      "gid://shopify/DraftOrder/#{id}" if id.match?(/\A\d+\z/)
    end

    def money(rental, problems)
      {
        amount: safe_money(problems, "locker line amount") { rental.locker_line_amount(hook["line_items"]) },
        order_total: safe_money(problems, "order total") { LockerPayment.money(hook["total_price"]) }
      }
    end

    def safe_money(problems, what)
      yield
    rescue ArgumentError
      problems << what
      nil
    end
  end
end
