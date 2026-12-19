# frozen_string_literal: true

class LockerRental
  # Compares what every locker decision still reads (the rentals' stored Shopify draft ids, the locker_payments rows)
  # with the payment checkout records and the payments ledger written beside them, and reports each kind of
  # difference once per run through Rails.error.report, with row ids only. Run by LockerPaymentRecordsCheckJob.
  #
  # It changes nothing, with one exception: a stored draft whose status the rental's own data does not settle (any
  # rental with a draft that is neither awaiting payment nor active with a paid_at) and that has no checkout record
  # yet is looked up at Shopify through the adapter. Its checkout is recorded only for a clear answer, under the
  # rental's row lock and only while the rental still stores that draft: paid; gone (void); or still payable (void,
  # with the draft queued for removal by LockerRental::VoidedDraftCleanup, since such a rental does not await
  # payment). Any other answer is reported.
  class PaymentRecordsCheck
    # Raised only to be reported: the old columns and the new records differ.
    class Difference < StandardError; end

    MAX_IDS = 100
    # A claim gets its draft within the request that made it, or on the renter's next look at the pay link; one still
    # without a draft after this long is reported (stale_claim).
    STALE_CLAIM_AGE = 1.day
    # Shopify's answer => the status recorded for a draft found paid or gone.
    RECORDED_STATUS = { paid: 'paid', gone: 'void' }.freeze
    # Shopify's answer for a draft still payable: recorded void, with the draft queued for removal.
    VOID_WHEN_PAYABLE = :open
    REFERENCE_TYPE = LockerRental.polymorphic_name
    PROVIDER = CheckoutRecords::PROVIDER
    SETTLED = CheckoutRecords::DRAFT_STATUS_SETTLED_SQL

    # The stored draft's checkout record (alias c) of the outer locker_rentals row.
    CHECKOUT_OF_STORED_DRAFT = <<~SQL.squish
      c.reference_type = '#{REFERENCE_TYPE}' AND c.reference_id = locker_rentals.id AND c.provider = '#{PROVIDER}'
      AND c.provider_id = locker_rentals.shopify_draft_order_id
    SQL

    # The checkout ids named by this environment's checkout tags among the tags of the stored order (alias po), whether
    # Shopify sent the tags as a comma-separated string or as an array (as Payments::ShopifyAdapter.tag_list reads
    # them). The prefix is made of the environment name only.
    CHECKOUT_TAG = "^#{Payments::ShopifyAdapter.checkout_tag_prefix}([0-9]+)$".freeze
    ORDER_CHECKOUT_TAG_IDS = <<~SQL.squish
      SELECT substring(btrim(t.tag) FROM '#{CHECKOUT_TAG}')::numeric AS checkout_id
      FROM unnest(CASE jsonb_typeof(po.payload->'tags')
                    WHEN 'string' THEN string_to_array(po.payload->>'tags', ',')
                    WHEN 'array' THEN ARRAY(SELECT jsonb_array_elements_text(po.payload->'tags'))
                  END) AS t(tag)
      WHERE btrim(t.tag) ~ '#{CHECKOUT_TAG}'
    SQL

    # check name => the query of the ids that differ
    CHECKS = {
      # rental ids: a stored draft the rental's data settles, without a checkout record
      'checkout_missing' => <<~SQL.squish,
        SELECT locker_rentals.id FROM locker_rentals
        WHERE locker_rentals.shopify_draft_order_id IS NOT NULL AND #{SETTLED}
          AND NOT EXISTS (SELECT 1 FROM payment_checkouts c WHERE #{CHECKOUT_OF_STORED_DRAFT})
        ORDER BY locker_rentals.id
      SQL
      # checkout ids: the stored draft's checkout is not open while the rental awaits payment, or not paid while it is
      # active with a paid_at
      'checkout_status_differs' => <<~SQL.squish,
        SELECT c.id FROM locker_rentals JOIN payment_checkouts c ON #{CHECKOUT_OF_STORED_DRAFT}
        WHERE #{SETTLED} AND c.status <> CASE locker_rentals.state WHEN 'await_payment' THEN 'open' ELSE 'paid' END
        ORDER BY c.id
      SQL
      # checkout ids: the stored draft's checkout is open while the rental's data does not settle it (the rental does
      # not await payment and is not active with a paid_at), so the draft is still payable; written by the records
      # check before it voided such drafts. Reported only: voiding these rows is left to the maintainers.
      'open_checkout_not_awaiting' => <<~SQL.squish,
        SELECT c.id FROM locker_rentals JOIN payment_checkouts c ON #{CHECKOUT_OF_STORED_DRAFT}
        WHERE c.status = 'open' AND NOT #{SETTLED}
        ORDER BY c.id
      SQL
      # checkout ids: an open checkout of a draft its rental does not store (or of a rental that is gone)
      'open_checkout_not_stored' => <<~SQL.squish,
        SELECT c.id FROM payment_checkouts c LEFT JOIN locker_rentals ON locker_rentals.id = c.reference_id
        WHERE c.reference_type = '#{REFERENCE_TYPE}' AND c.status = 'open'
          AND locker_rentals.shopify_draft_order_id IS DISTINCT FROM c.provider_id
        ORDER BY c.id
      SQL
      # locker payment ids: an applied payment whose stored order names the checkout it was paid through (its checkout
      # tag) or the draft (draft_order_id), and the rental has no checkout record with a draft of what it names, so no
      # checkout was paid by it (the rental's open checkout, if any, stays open). Only while the order's payload is kept
      # (PurgeProcessedOrderPayloadsJob blanks it later).
      'paid_draft_without_checkout' => <<~SQL.squish,
        SELECT DISTINCT lp.id FROM locker_payments lp
        JOIN processed_orders po ON po.provider = '#{PROVIDER}'
          AND po.provider_ref IN (lp.shopify_order_id, lp.shopify_order_id || '/fulfilled')
        WHERE lp.status = 'applied' AND (
          (po.payload->>'draft_order_id' ~ '^[0-9]+$' AND NOT EXISTS (
            SELECT 1 FROM payment_checkouts c
            WHERE c.reference_type = '#{REFERENCE_TYPE}' AND c.reference_id = lp.locker_rental_id
              AND c.provider = '#{PROVIDER}' AND c.provider_id = 'gid://shopify/DraftOrder/' || (po.payload->>'draft_order_id')))
          OR EXISTS (
            SELECT 1 FROM (#{ORDER_CHECKOUT_TAG_IDS}) tagged
            WHERE NOT EXISTS (
              SELECT 1 FROM payment_checkouts c
              WHERE c.id = tagged.checkout_id AND c.reference_type = '#{REFERENCE_TYPE}'
                AND c.reference_id = lp.locker_rental_id AND c.provider = '#{PROVIDER}' AND c.provider_id IS NOT NULL)))
        ORDER BY lp.id
      SQL
      # locker payment ids: no ledger entry
      'ledger_entry_missing' => <<~SQL.squish,
        SELECT lp.id FROM locker_payments lp WHERE lp.ledger_entry_id IS NULL ORDER BY lp.id
      SQL
      # locker payment ids: the linked entry is not this payment's (kind, provider, order id or amount)
      'ledger_entry_differs' => <<~SQL.squish,
        SELECT lp.id FROM locker_payments lp JOIN payment_ledger_entries e ON e.id = lp.ledger_entry_id
        WHERE e.kind <> 'payment' OR e.provider <> '#{PROVIDER}' OR e.provider_ref <> lp.shopify_order_id
           OR e.amount IS DISTINCT FROM lp.amount
        ORDER BY lp.id
      SQL
      # locker payment ids: reversed (reversed_at: refunded, or voided by Shopify) without a reversal entry, a reversal
      # entry without reversed_at, or refunded without reversed_at
      'reversal_differs' => <<~SQL.squish
        SELECT lp.id FROM locker_payments lp
        WHERE (lp.reversed_at IS NOT NULL) <> EXISTS (
                SELECT 1 FROM payment_ledger_entries v WHERE v.reversed_entry_id = lp.ledger_entry_id)
           OR (lp.status = 'refunded' AND lp.reversed_at IS NULL)
        ORDER BY lp.id
      SQL
    }.freeze

    def self.run(adapter: Payments::ShopifyAdapter.new) = new(adapter).run

    def initialize(adapter)
      @adapter = adapter
    end

    # Reports the differences first (database only), then records the drafts Shopify settles, so a Shopify failure
    # never stops the comparison from being reported. Returns { check name => ids } of what it reported.
    def run
      found = report_all(CHECKS.transform_values { |sql| connection.select_values(sql) }.merge('stale_claim' => stale_claims))
      found.merge(report_all('checkout_status_unclear' => record_unrecorded_checkouts))
    end

    private

    # checkout ids: an open claim with no draft, older than STALE_CLAIM_AGE (open_checkout_not_stored does not see it
    # when its rental stores no draft either).
    def stale_claims
      PaymentCheckout.open.where(reference_type: REFERENCE_TYPE, provider_id: nil)
                     .where(created_at: ..STALE_CLAIM_AGE.ago).order(:id).ids
    end

    def connection = LockerRental.connection

    # The rental ids whose draft could not be recorded.
    def record_unrecorded_checkouts
      LockerRental.with_unrecorded_draft_status.order(:id).pluck(:id, :shopify_draft_order_id).reject do |rental_id, gid|
        answer = @adapter.checkout_status(gid)
        (answer == VOID_WHEN_PAYABLE || RECORDED_STATUS.key?(answer)) && record_checkout(rental_id, gid, answer)
      end.map(&:first)
    end

    # Under the row lock, only while the rental still stores `gid` without a checkout record and its data still does
    # not settle it (a rental changed since is looked at again next run; one recorded is not asked again). A payable
    # draft is recorded void and queued for removal (LockerRental#void_unrecorded_payable_draft). True when recorded
    # or no longer due.
    def record_checkout(rental_id, gid, answer)
      LockerRental.transaction do
        rental = LockerRental.with_unrecorded_draft_status.lock.find_by(id: rental_id, shopify_draft_order_id: gid)
        next true unless rental
        next rental.void_unrecorded_payable_draft(gid) if answer == VOID_WHEN_PAYABLE

        LockerRental.insert_checkout_record(rental_id, gid, status: RECORDED_STATUS.fetch(answer),
                                                            term: rental.owned_until&.to_date)
      end
    end

    def report_all(found)
      found.reject { |_, ids| ids.empty? }.each { |name, ids| report(name, ids) }
    end

    def report(name, ids)
      Rails.error.report(
        Difference.new("locker payment records differ: #{name}"),
        handled: true, severity: :error, context: { check: name, count: ids.size, ids: ids.first(MAX_IDS) }
      )
    end
  end
end
