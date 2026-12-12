# frozen_string_literal: true

class ShopOrderApplier
  # The cancellation (orders/cancelled) of a locker order paid in cash. Staff take cash by fulfilling the order while
  # Shopify still shows its payment pending (orders/fulfilled); cancelling that order voids the payment, so the cash
  # payment recorded from it is reversed and, when the rental's current term rested on it, the rental goes back to
  # awaiting payment (LockerRental#reverse_voided_payment). After the commit the renter gets the checkout mail when the
  # rental went back, and staff get a notice either way. A rental kept as it is is also refused on the order and
  # reported.
  #
  # Only cash payments are reversed: the cancellation of an order paid by card, or of one with no locker payment, is
  # recorded only (refunds stay with staff). A cash order cancelled without its payment voided is refused for staff to
  # reconcile. The payment is found by the order id, so Shopify is never asked, and a replayed cancellation finds the
  # payment reversed and does nothing more. A cancellation that arrives while the order's cash delivery is stored but not
  # applied yet raises CashPaymentNotApplied, so it is retried like any failed attempt (ApplyProcessedOrderJob) and
  # reverses the payment once that delivery has recorded it. A cancellation applied before that delivery was even stored
  # finds nothing; the delivery reverses its payment when it records it (LockerHandler, through #reverse).
  class LockerCancellationHandler < Handler
    def self.kind = "locker"

    # Only a cancellation is asked (ShopOrderApplier.handlers_for).
    def self.applies_to?(event) = event.kinds.include?(kind)

    def call
      fulfilled = cash_delivery
      return unless fulfilled
      raise CashPaymentNotApplied, "cash delivery of order #{plan.id} is not applied yet" unless fulfilled.applied?

      payment = LockerPayment.find_by(shopify_order_id: plan.id)
      return unless payment

      hook["financial_status"] == "voided" ? reverse(payment) : refuse_not_voided(payment)
    end

    # Reverses the voided cash payment `payment` of this order, sends the mails and syncs the draft after the commit, or
    # refuses and reports a rental kept as it is. Also called by LockerHandler for a cancellation applied first.
    def reverse(payment)
      rental = payment.locker_rental
      reversal = rental.reverse_voided_payment(payment)
      return unless reversal

      reversal.returned? ? send_back_to_payment(rental) : keep(payment, reversal)
      notify_staff(rental, payment, reversal.outcome)
    end

    private

    # The order's stored cash payment delivery (orders/fulfilled), or nil when it was paid otherwise.
    def cash_delivery
      ProcessedOrder.find_by(provider: PROVIDER, provider_ref: ProcessedOrder.ref_for(plan.id, "orders/fulfilled"))
    end

    def send_back_to_payment(rental)
      rental.notify_after_commit
      applier.after_commit("locker_draft_sync") { rental.sync_shopify_draft_order_after_commit }
    end

    def keep(payment, reversal)
      applier.refuse(["locker payment #{payment.id} reversed, rental #{payment.locker_rental_id} kept: #{reversal.outcome}",
                      reversal.detail].compact.join(": "))
      applier.report_unresolved(plan, LockerReversalKept, "locker", "was voided; its rental was kept: #{reversal.outcome}",
                                locker_payment_id: payment.id, locker_rental_id: payment.locker_rental_id)
    end

    def refuse_not_voided(payment)
      status = hook["financial_status"].to_s.first(32)
      applier.refuse("locker payment #{payment.id} not reversed: cancelled order is #{status.presence || 'no status'}")
      applier.report_unresolved(plan, LockerCashOrderNotVoided, "locker", "was cancelled without its cash payment voided",
                                locker_payment_id: payment.id, financial_status: status)
    end

    def notify_staff(rental, payment, outcome)
      applier.after_commit("locker_payment_voided_mail") do
        LockerMailer.with(locker_rental: rental, locker_payment: payment, outcome: outcome.to_s).payment_voided.deliver_later
      end
    end
  end
end
