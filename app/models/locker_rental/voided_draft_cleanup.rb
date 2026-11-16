# frozen_string_literal: true

class LockerRental
  # Removes at Shopify the drafts of locker checkouts that were voided while they could still be paid (queued by
  # CheckoutRecords: last term's open checkout at a new term, or an open checkout replaced by another draft), and
  # records each outcome on the checkout row.
  #
  # Per queued checkout: the row is claimed first (PaymentCheckout#claim_cleanup, a conditional UPDATE holding it for
  # PaymentCheckout::CLEANUP_LEASE), so two runs, or a run and the renewal's own attempt, never work on it at once.
  # The draft is fetched and must carry this environment's locker tag; a paid draft is never deleted (outcome "paid",
  # reported for staff), a payable one is deleted ("deleted"), and one Shopify no longer has is "gone". The outcome
  # and the forgetting of the rental's stored id (only while it is still this draft) are written together.
  #
  # Anything else (Shopify refuses or does not answer, a draft of another environment, an unexpected status, any
  # error) leaves the checkout queued for the next run, after its lease. Each run reports, once, the checkouts it
  # left queued (a stable message, ids in the context) and the first exception of each class. Nothing in the
  # database is deleted. Run by LockerVoidedDraftCleanupJob (config/recurring.yml).
  class VoidedDraftCleanup
    BATCH = 100
    REPORTED_LIMIT = 20
    SUMMARY_MESSAGE = "locker voided draft cleanup: drafts not removed"
    PAID_MESSAGE = "locker voided draft cleanup: a voided checkout's draft was paid"
    OUTCOMES = { deleted: "deleted", cleared: "gone", kept: "paid" }.freeze

    # Reported only: a voided checkout's draft is still there, or turned out to be paid.
    class Unresolved < StandardError; end

    # counts: outcome => number ("deleted", "gone", "paid", "unresolved"); unresolved: ["checkout <id>: <why>", ...]
    Report = Data.define(:counts, :unresolved)

    def self.run(checkouts = PaymentCheckout.where(reference_type: LockerRental.polymorphic_name), now: Time.current)
      new(now).run(checkouts)
    end

    def initialize(now)
      @now = now
      @counts = Hash.new(0)
      @unresolved = {} # checkout id => why
      @paid = []
      @errors = {} # exception class => [first error, checkout id]
    end

    # Works through the queued checkouts of `checkouts` that no attempt holds, oldest first, at most BATCH.
    def run(checkouts)
      checkouts.cleanup_due(@now).order(:id).limit(BATCH).each { |checkout| clean(checkout) }
      report
      Report.new(counts: @counts.dup, unresolved: @unresolved.map { |id, why| "checkout #{id}: #{why}" })
    end

    private

    def clean(checkout)
      return unless checkout.claim_cleanup(@now) # another attempt took it meanwhile

      outcome = OUTCOMES.fetch(remove(checkout))
      settle(checkout, outcome)
    rescue StandardError => e
      note_error(checkout, e)
    end

    # :deleted, :cleared (Shopify no longer has it) or :kept (paid); refuses (OrphanDraftRefused) a draft without
    # this environment's locker tag, or in a status that is neither payable nor paid.
    def remove(checkout)
      LockerRental.settle_orphan_draft(checkout.provider_id, "the draft order is not a locker draft of this environment") do |tags|
        LockerRental.draft_order_processable?(tags)
      end
    end

    # The outcome and the rental's stored id, together; the stored id is forgotten only while it is this draft.
    def settle(checkout, outcome)
      PaymentCheckout.transaction do
        next unless checkout.record_cleanup(outcome)

        LockerRental.find_by(id: checkout.reference_id)&.forget_draft_order_id(checkout.provider_id)
        @counts[outcome] += 1
        @paid << checkout.id if outcome == "paid"
      end
    end

    # Keeps the failure for the run's report (#report): the checkout stays queued.
    def note_error(checkout, error)
      @counts["unresolved"] += 1
      @unresolved[checkout.id] = "#{error.class}: #{error.message}"
      @errors[error.class] ||= [error, checkout.id] unless error.is_a?(LockerRental::OrphanDraftRefused)
    end

    def report
      @errors.each_value do |error, checkout_id|
        Rails.error.report(error, handled: true, context: { payment_checkout_id: checkout_id, where: self.class.name })
      end
      tell(PAID_MESSAGE, @paid) if @paid.any?
      tell(SUMMARY_MESSAGE, @unresolved.keys, unresolved: @unresolved.values.first(REPORTED_LIMIT)) if @unresolved.any?
    end

    def tell(message, ids, **context)
      Rails.error.report(Unresolved.new(message), handled: true, severity: :error,
                                                  context: { count: ids.size, payment_checkout_ids: ids.first(REPORTED_LIMIT), **context })
    end
  end
end
