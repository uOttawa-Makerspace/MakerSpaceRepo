# frozen_string_literal: true

# One payment request sent to a provider (a Shopify draft order today): who it is for, the term it pays for
# (a locker rental's owned_until date), the provider's id for it, and whether it is open, paid or void.
# A reference has at most one open checkout. A checkout is claimed before the provider is asked for it, so an open
# (or a voided) one may have no provider id yet; a paid one always has it. Written for locker rentals
# (LockerRental::CheckoutRecords).
#
# A checkout voided while its draft could still be paid is queued for the draft's removal (cleanup_status pending);
# the removal records its outcome here: deleted, gone (the provider no longer had it) or paid (never deleted). A
# checkout whose draft was found paid, by the cleanup or by a payment recorded through it, is paid itself.
class PaymentCheckout < ApplicationRecord
  # How long an attempt holds a queued removal before another may take it again.
  CLEANUP_LEASE = 30.minutes

  belongs_to :reference, polymorphic: true

  enum :status, { open: "open", paid: "paid", void: "void" }, validate: true
  enum :cleanup_status, { pending: "pending", deleted: "deleted", gone: "gone", paid: "paid" },
       prefix: :cleanup, validate: { allow_nil: true }

  validates :provider, presence: true
  validates :provider_id, presence: true, if: :paid?
  validates :provider_id, uniqueness: { scope: :provider }, allow_nil: true
  validates :reference_id, uniqueness: { scope: :reference_type, conditions: -> { open } }, if: :open?

  # The queued removals no attempt holds at `now`.
  scope :cleanup_due, lambda { |now = Time.current|
    void.cleanup_pending.where("cleanup_attempted_at IS NULL OR cleanup_attempted_at <= ?", now - CLEANUP_LEASE)
  }

  # The checkouts a payment recorded through their draft may mark paid: open or voided ones, whose removal is not
  # recorded as done otherwise (a deleted or gone draft cannot have been paid).
  scope :payable_by_order, lambda {
    where(status: %w[open void]).where("cleanup_status IS NULL OR cleanup_status IN ('pending', 'paid')")
  }

  # The checkouts that were voided, including those paid since (a cleanup is only ever recorded on a voided checkout).
  scope :ever_voided, -> { where("status = 'void' OR cleanup_status IS NOT NULL") }

  # Takes the queued removal for one attempt (a conditional UPDATE: one attempt per lease). True when taken.
  def claim_cleanup(now = Time.current)
    self.class.cleanup_due(now).where(id: id).update_all(cleanup_attempted_at: now) == 1
  end

  # Records the removal's outcome ("deleted", "gone" or "paid") while it is still queued, on the row and on this
  # instance (reloaded). A draft found paid also marks the checkout paid: the money reached the provider, and what
  # keeps it off the rental is the payment's hold, not this status. True when recorded.
  def record_cleanup(outcome)
    recorded = self.class.cleanup_pending.where(id: id).update_all(
      ["cleanup_status = :outcome, status = CASE WHEN :outcome = 'paid' THEN 'paid' ELSE status END, updated_at = :now",
       { outcome: outcome, now: Time.current }]
    ) == 1
    reload if recorded
    recorded
  end
end
