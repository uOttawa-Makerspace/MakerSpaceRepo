# frozen_string_literal: true

class LockerRental
  # A cash payment of the rental that Shopify voided (its order was cancelled while the payment was still pending): the
  # payment is reversed in the payments ledger, and the rental goes back to awaiting payment when its current term rests
  # on that payment. Called by ShopOrderApplier::LockerCancellationHandler, which sends the mails and syncs the stored
  # draft after the commit.
  module PaymentReversals
    # What #reverse_voided_payment did. outcome: :returned (the rental is awaiting payment again), or why the rental was
    # kept as it is: :payment_not_applied (the payment was held or decided, so the rental never rested on it),
    # :rental_not_active, :later_payment (a later payment pays the rental now) or :not_returnable (a validation refused
    # the move, for example a held payment staff still have to decide on, or a deactivated renter). detail: the
    # refusing validation messages of :not_returnable, else nil.
    Reversal = Data.define(:outcome, :detail) do
      def returned? = outcome == :returned
    end

    # Under the row lock: reverses `payment` (LockerPayment#reverse_voided!) and, when the rental's current term rests on
    # it, moves the rental back to awaiting payment and voids its open checkouts (#void_unpayable_checkouts), for the
    # same term. The caller then calls #notify_after_commit (the checkout mail) and, after the commit,
    # #sync_shopify_draft_order_after_commit. A Reversal, or nil when the payment was already reversed (a replayed
    # cancellation does nothing).
    def reverse_voided_payment(payment)
      transaction do
        lock!
        next unless payment.reverse_voided!

        kept = kept_after_reversal(payment)
        kept ? Reversal.new(kept, nil) : return_to_payment
      end
    end

    private

    def kept_after_reversal(payment)
      return :payment_not_applied unless payment.applied?
      return :rental_not_active unless active?

      :later_payment if locker_payments.applied.where(reversed_at: nil).where('id > ?', payment.id).exists?
    end

    # The move is refused like any staff move would be (the validations of awaiting payment); the rental is then
    # reloaded, unchanged.
    def return_to_payment
      update!(state: :await_payment)
      void_unpayable_checkouts
      Reversal.new(:returned, nil)
    rescue ActiveRecord::RecordInvalid
      detail = errors.full_messages.to_sentence
      reload
      Reversal.new(:not_returnable, detail)
    end
  end
end
