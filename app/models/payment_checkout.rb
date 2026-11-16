# frozen_string_literal: true

# One payment request sent to a provider (a Shopify draft order today): who it is for, the term it pays for
# (a locker rental's owned_until date), the provider's id for it, and whether it is open, paid or void.
# A reference has at most one open checkout. A checkout is claimed before the provider is asked for it, so an open
# (or a voided) one may have no provider id yet; a paid one always has it. Written for locker rentals
# (LockerRental::CheckoutRecords).
#
# A checkout voided while its draft could still be paid is queued for the draft's removal (cleanup_status pending);
# the removal records its outcome here: deleted, gone (the provider no longer had it) or paid (never deleted). A
# checkout whose cleanup found its draft paid may later be paid itself.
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

  # Takes the queued removal for one attempt (a conditional UPDATE: one attempt per lease). True when taken.
  def claim_cleanup(now = Time.current)
    self.class.cleanup_due(now).where(id: id).update_all(cleanup_attempted_at: now) == 1
  end

  # Records the removal's outcome ("deleted", "gone" or "paid") while it is still queued, on the row and on this
  # instance. True when recorded.
  def record_cleanup(outcome)
    recorded = self.class.cleanup_pending.where(id: id).update_all(cleanup_status: outcome, updated_at: Time.current) == 1
    @attributes.write_from_database("cleanup_status", outcome) if recorded
    recorded
  end
end
