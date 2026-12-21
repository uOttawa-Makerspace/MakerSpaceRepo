# frozen_string_literal: true

class LockerRental
  # Payments the rental could not apply (LockerPayment status held), and what they mean for the rental: the status and
  # hold reason a newly paid order gets, what a held payment records, one curable held payment settled by an
  # assignment, and the one rule that keeps the renter from being asked to pay twice while a payment for the rental
  # itself is held (no move into awaiting payment, no new pay link).
  module HeldPayments
    extend ActiveSupport::Concern

    # Hold reasons that assigning (or reactivating) can cure; a payment held because the rental was cancelled is
    # only ever refunded or dismissed.
    SETTLEABLE_HOLD_REASONS = %w[renter_ineligible not_activatable].freeze

    # Hold reasons of a payment that paid for this rental itself (not a duplicate of an earlier payment): while one is
    # held, asking the renter to pay again could charge them twice.
    RENTER_PAID_HOLD_REASONS = [*SETTLEABLE_HOLD_REASONS, 'rental_cancelled', 'checkout_void'].freeze

    included do
      # A rental is not sent (back) to awaiting payment while #payment_held?: staff settle that payment first. A
      # duplicate of an earlier payment (already_paid) does not block it.
      validate -> { errors.add(:state, :held_payment_undecided) if payment_held? }, if: :entering_await_payment?

      # Rentals with at least one payment staff still have to decide on (LockerPayment status held). The single
      # rule behind the staff list section, the badge in the tables and the alert on the rental page.
      scope :with_held_payment, lambda {
        where(LockerPayment.held.where('locker_payments.locker_rental_id = locker_rentals.id').arel.exists)
      }
    end

    # Whether a payment that paid for the rental itself is held (RENTER_PAID_HOLD_REASONS): the one rule behind
    # refusing a move into awaiting payment and refusing a new pay link. A held payment Shopify has since voided
    # (reversed_at, LockerPayment#reverse_voided!) paid nothing, so it does not count; staff still dismiss it.
    def payment_held?
      locker_payments.held.where(hold_reason: RENTER_PAID_HOLD_REASONS, reversed_at: nil).exists?
    end

    # Staff assigned this rental active: ONE of its held payments (the oldest that this can cure) is now the
    # applied payment. Any other held payment stays held on purpose: a second charge for the same rental is a
    # duplicate, and must stay visible so staff refund it. Call inside the transaction of the assigning save.
    # Returns the number of payments applied (0 or 1).
    def settle_held_payments!(by: nil)
      # Oldest first; one lost to a concurrent refund/dismiss (mark_applied! is a conditional UPDATE) is skipped
      # and the next curable one is tried. At most one is ever applied. One Shopify has voided paid nothing and is never
      # applied.
      curable = locker_payments.held.where(hold_reason: SETTLEABLE_HOLD_REASONS, reversed_at: nil)
      curable.order(:paid_at, :id).each do |payment|
        return 1 if payment.mark_applied!(by: by)
      end
      0
    end

    private

    def entering_await_payment? = persisted? && state_changed? && await_payment?

    # The status and hold reason a newly paid order gets, read under the row lock (#record_payment). `draft_gid` is
    # the draft the order was paid through, or nil.
    def new_payment_status(draft_gid)
      reason = unpayable_reason(draft_gid)
      reason ? ['held', reason] : ['applied', nil]
    end

    # Why a newly paid order cannot be applied to the rental, or nil when it can.
    def unpayable_reason(draft_gid)
      return 'rental_cancelled' if cancelled?
      return 'checkout_void' if voided_checkout?(draft_gid)
      return 'renter_ineligible' unless renter_eligible?

      # already active and already paid for: this one is a duplicate charge (a renewal goes through await_payment)
      'already_paid' if already_paid?
    end

    # A held payment still says what happened to the money: the checkout of the draft the order names is paid (keeping
    # its term). One paid through a voided checkout also has the rental forget that draft when it still stores it (the
    # payment keeps its id), as the voided draft cleanup would. Reported once.
    def record_held_payment(payment, draft_gid)
      record_held_checkout_paid(draft_gid) if draft_gid
      forget_draft_order_id(draft_gid) if payment.checkout_void?
      report_held_payment(payment)
    end

    # One report per held payment, after the outermost commit, ids only (no email, no name).
    def report_held_payment(payment)
      ActiveRecord.after_all_transactions_commit do
        Rails.error.report(
          LockerPayment::Held.new(
            "locker payment #{payment.id} (rental #{id}, user #{rented_by_id}) is held: #{payment.hold_reason}"
          ),
          handled: true, severity: :error,
          context: { locker_payment_id: payment.id, locker_rental_id: id, user_id: rented_by_id, hold_reason: payment.hold_reason }
        )
      end
    end
  end
end
