# frozen_string_literal: true

class LockerRental
  # Removes at Shopify the drafts of locker checkouts that were voided while they could still be paid (queued by
  # CheckoutRecords: last term's open checkout at a new term, or an open checkout replaced by another draft), and
  # records each outcome on the checkout row.
  #
  # Per queued checkout: the row is claimed first (PaymentCheckout#claim_cleanup, a conditional UPDATE holding it for
  # PaymentCheckout::CLEANUP_LEASE), so two runs, or a run and the renewal's own attempt, never work on it at once.
  # The draft is fetched and must carry this environment's locker tag; a paid draft is never deleted (outcome "paid",
  # reported unless a payment through it is already recorded), a payable one is deleted ("deleted"), and one Shopify no
  # longer has is "gone". The outcome and the forgetting of the rental's stored id (only while it is still this draft)
  # are written together.
  #
  # Anything else (Shopify refuses or does not answer, a draft of another environment, an unexpected status, any
  # error) leaves the checkout queued for the next run, after its lease. Each run reports, once, the checkouts it
  # left queued (a stable message; ids, the reasons and how long each has been queued in the context) and the first
  # exception of each class. Nothing in the database is deleted. Run by LockerVoidedDraftCleanupJob
  # (config/recurring.yml).
  class VoidedDraftCleanup
    BATCH = 100
    REPORTED_LIMIT = 20
    SUMMARY_MESSAGE = "locker voided draft cleanup: drafts not removed"
    PAID_MESSAGE = "locker voided draft cleanup: a voided checkout's draft was paid"
    # LockerRental.settle_orphan_draft's answer => the cleanup status recorded
    STATUSES = { deleted: "deleted", cleared: "gone", kept: "paid" }.freeze

    # Reported only: a voided checkout's draft is still there, or turned out to be paid.
    class Unresolved < StandardError; end

    # counts: outcome => number ("deleted", "gone", "paid", "unresolved"); unresolved: ["checkout <id>: <why>", ...]
    Report = Data.define(:counts, :unresolved)

    def self.run(checkouts = PaymentCheckout.where(reference_type: LockerRental.polymorphic_name), now: Time.current)
      new(now).run(checkouts)
    end

    def initialize(now)
      @now = now
      @settled = [] # the checkouts whose cleanup status this run recorded
      @failures = {} # checkout => the error that left it queued
    end

    # Works through the queued checkouts of `checkouts` that no attempt holds, oldest first, at most BATCH.
    def run(checkouts)
      checkouts.cleanup_due(@now).order(:id).limit(BATCH).each { |checkout| clean(checkout) }
      report
      Report.new(counts: counts, unresolved: @failures.map { |checkout, error| "checkout #{checkout.id}: #{describe(error)}" })
    end

    private

    def clean(checkout)
      return unless checkout.claim_cleanup(@now) # another attempt took it meanwhile

      settle(checkout, remove(checkout))
    rescue StandardError => e
      note_error(checkout, e)
    end

    # The cleanup status: "deleted", "gone" or "paid"; refuses (OrphanDraftRefused) a draft without this environment's
    # locker tag, or in a status that is neither payable nor paid.
    def remove(checkout)
      answer = LockerRental.settle_orphan_draft(checkout.provider_id, "the draft order is not a locker draft of this environment") do |tags|
        LockerRental.draft_order_processable?(tags)
      end
      STATUSES.fetch(answer)
    end

    # The status and the rental's stored id, together; the stored id is forgotten only while it is this draft.
    def settle(checkout, status)
      PaymentCheckout.transaction do
        next unless checkout.record_cleanup(status)

        LockerRental.find_by(id: checkout.reference_id)&.forget_draft_order_id(checkout.provider_id)
        @settled << checkout
      end
    end

    # Keeps the failure for the run's report (#report): the checkout stays queued.
    def note_error(checkout, error) = @failures[checkout] = error

    def counts
      tally = @settled.map(&:cleanup_status).tally
      @failures.empty? ? tally : tally.merge("unresolved" => @failures.size)
    end

    def describe(error) = "#{error.class}: #{error.message}"

    def report
      first_errors.each do |checkout, error|
        Rails.error.report(error, handled: true, context: { payment_checkout_id: checkout.id, where: self.class.name })
      end
      paid = without_recorded_payment(@settled.select(&:cleanup_paid?)).map(&:id)
      tell(PAID_MESSAGE, paid) if paid.any?
      report_unresolved if @failures.any?
    end

    # The paid drafts' checkouts whose rental has no payment recorded through that draft yet. One that has is already
    # in front of staff as that payment (held as checkout_void when it arrived after the void), so it is settled there
    # once and not reported again.
    def without_recorded_payment(checkouts)
      recorded = LockerPayment.where(shopify_draft_order_id: checkouts.map(&:provider_id))
                              .pluck(:locker_rental_id, :shopify_draft_order_id)
      checkouts.reject { |checkout| recorded.include?([checkout.reference_id, checkout.provider_id]) }
    end

    # The first unexpected exception of each class (a refusal is in the summary only).
    def first_errors
      @failures.reject { |_, error| error.is_a?(LockerRental::OrphanDraftRefused) }.uniq { |_, error| error.class }
    end

    # The checkouts left queued, with why and how long each has been queued (hours).
    def report_unresolved
      shown = @failures.first(REPORTED_LIMIT)
      tell(SUMMARY_MESSAGE, @failures.keys.map(&:id),
           unresolved: shown.map { |checkout, error| "checkout #{checkout.id}: #{describe(error)}" },
           queued_hours: shown.to_h { |checkout, _| [checkout.id, queued_hours(checkout)] })
    end

    # A queued checkout always has cleanup_queued_at (payment_checkouts_cleanup_subject_check).
    def queued_hours(checkout) = ((@now - checkout.cleanup_queued_at) / 1.hour).floor

    def tell(message, ids, **context)
      Rails.error.report(Unresolved.new(message), handled: true, severity: :error,
                                                  context: { count: ids.size, payment_checkout_ids: ids.first(REPORTED_LIMIT), **context })
    end
  end
end
