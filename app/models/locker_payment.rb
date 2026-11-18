# frozen_string_literal: true

# One Shopify order that paid a locker rental. Immutable fact: only its status moves
# (applied | held | refunded | dismissed). A held payment is one that could not be applied to the
# rental (see HOLD_REASONS); it stays held until staff settle it (the rental is assigned active, or
# they mark it refunded or dismissed). Never deleted. Created only through LockerRental#record_payment.
# Each one also has a payment entry in the payments ledger (ledger_entry), inserted with it, and a refunded one, or a
# cash payment Shopify voided (#reverse_voided!), a reversal entry, written with reversed_at. A held payment that was
# voided no longer counts as the renter having paid (LockerRental::HeldPayments).
class LockerPayment < ApplicationRecord
  belongs_to :locker_rental
  belongs_to :resolved_by, class_name: "User", optional: true
  belongs_to :ledger_entry, class_name: "PaymentLedgerEntry", optional: true

  enum :status,
       { applied: "applied", held: "held", refunded: "refunded", dismissed: "dismissed" },
       validate: true
  enum :hold_reason,
       { renter_ineligible: "renter_ineligible", rental_cancelled: "rental_cancelled", not_activatable: "not_activatable",
         # a second payment for a rental that is already active and paid: a duplicate charge, to refund
         already_paid: "already_paid",
         # paid through a checkout that had been voided (the rental left awaiting payment, or started a new term since):
         # never applied to the rental's current term
         checkout_void: "checkout_void" },
       validate: { allow_nil: true }

  NOTE_MAX_LENGTH = 500
  MONEY_MAX = BigDecimal("99999999.99") # precision 10, scale 2

  # A Shopify money string/number as a BigDecimal with 2 decimals; nil when blank. Raises ArgumentError for
  # anything malformed, negative or out of range for the column, so the caller can store nil and report it.
  def self.money(value)
    return nil if value.blank?

    amount = BigDecimal(value.to_s.strip, exception: false)
    raise ArgumentError, "malformed amount" if amount.nil? || !amount.finite?
    raise ArgumentError, "amount out of range" if amount.negative? || amount.round(2) > MONEY_MAX

    amount.round(2)
  end

  # One statement: the order's payment entry in the ledger, only while the order has no payment row (ON CONFLICT DO
  # NOTHING on the one-payment-per-order index), then the payment row linked to it (ON CONFLICT DO NOTHING on the
  # order id). An entry already there for the order, that no other payment links, is linked instead.
  INSERT_WITH_LEDGER_ENTRY_SQL = <<~SQL.squish
    WITH entry AS (
      INSERT INTO payment_ledger_entries (provider, provider_ref, amount, kind, created_at, updated_at)
      SELECT :provider, :shopify_order_id, :amount, 'payment', :now, :now
      WHERE NOT EXISTS (SELECT 1 FROM locker_payments WHERE shopify_order_id = :shopify_order_id)
      ON CONFLICT (provider, provider_ref) WHERE kind = 'payment' DO NOTHING
      RETURNING id
    )
    INSERT INTO locker_payments (locker_rental_id, shopify_order_id, shopify_draft_order_id, paid_at, amount, currency,
                                 order_total, status, hold_reason, resolved_at, ledger_entry_id, created_at, updated_at)
    VALUES (:locker_rental_id, :shopify_order_id, :shopify_draft_order_id, :paid_at, :amount, :currency, :order_total,
            :status, :hold_reason, :resolved_at,
            COALESCE((SELECT id FROM entry),
                     (SELECT e.id FROM payment_ledger_entries e
                      WHERE e.provider = :provider AND e.provider_ref = :shopify_order_id AND e.kind = 'payment'
                        AND NOT EXISTS (SELECT 1 FROM locker_payments p WHERE p.ledger_entry_id = e.id))),
            :now, :now)
    ON CONFLICT (shopify_order_id) DO NOTHING
    RETURNING id
  SQL

  # Inserts a payment row and its payment entry in the payments ledger together, in one statement, unless the order id
  # is already recorded: then neither is written. `attributes`: locker_rental_id, shopify_order_id,
  # shopify_draft_order_id (the draft the order was paid through, or nil), paid_at, amount, currency, order_total,
  # status, hold_reason, resolved_at. The new payment's id, or nil. Only for
  # LockerRental#record_payment.
  def self.insert_with_ledger_entry(attributes)
    sql = sanitize_sql_array([INSERT_WITH_LEDGER_ENTRY_SQL,
                              { **attributes, provider: Payments::ShopifyAdapter::PROVIDER, now: Time.current }])
    # exec_query, not select_value: a write, so it clears the query cache
    connection.exec_query(sql).rows.first&.first
  end

  # What staff may resolve a held payment as.
  RESOLUTIONS = %w[refunded dismissed].freeze

  # Raised only to be reported (Rails.error.report): a paid order was recorded but not applied.
  class Held < StandardError; end
  # Raised only to be reported: a figure of a paid order was malformed or out of range and was stored as nil.
  class MalformedPaymentAmount < StandardError; end

  # Held -> applied, as one conditional UPDATE, only by LockerRental#settle_held_payments! (assigning the rental
  # active). Staff cannot apply a payment by hand: on an active rental a held payment is a duplicate (refund it)
  # or one that arrived after the assignment (dismiss it with a note). Also moves the rental's display-only
  # paid_at, and pays the checkout of the draft this payment was paid through (the rental's stored draft when the order
  # named none). Call in a transaction that holds the rental lock.
  def mark_applied!(by:)
    now = Time.current
    changed = self.class.held.where(id: id).update_all(
      status: "applied", resolved_at: now, resolved_by_id: by&.id, updated_at: now
    )
    return false unless changed == 1

    reload
    locker_rental.stamp_paid_at(paid_at)
    locker_rental.record_checkout_paid(shopify_draft_order_id)
    true
  end

  # Staff decision on a held payment. One conditional UPDATE, so it cannot race with the payment being
  # settled by an assignment (whichever commits first wins, the other returns false). A refund also sets
  # reversed_at (unless the payment was already reversed) and writes the reversal of the payment's ledger entry, in the same transaction.
  def resolve!(resolution, by:, note: nil)
    raise ArgumentError, "unknown resolution #{resolution.inspect}" unless RESOLUTIONS.include?(resolution.to_s)

    transaction do
      changed = self.class.held.where(id: id).update_all(resolution_columns(resolution.to_s, by, note)) == 1
      reload if changed
      record_reversal_in_ledger if changed && refunded?
      changed
    end
  end

  # Shopify voided this payment (a cash order cancelled while its payment was still pending): it is reversed, once.
  # One conditional UPDATE claims it (reversed_at), and the reversal of its ledger entry is written in the same
  # transaction. The status stays as it was: it still says how the payment was applied or decided. True when reversed
  # here; false when it already was (refunded, or a replayed cancellation).
  def reverse_voided!
    transaction do
      now = Time.current
      claimed = self.class.where(id: id, reversed_at: nil).update_all(reversed_at: now, updated_at: now) == 1
      return false unless claimed

      reload
      record_reversal_in_ledger
      true
    end
  end

  # This payment's entry in the payments ledger, written and linked (ledger_entry_id) the first time. Safe to call
  # again, and never raises on a row already there: the entry is written with ON CONFLICT DO NOTHING
  # (PaymentLedgerEntry.record_payment), and linked only while this payment has no entry and no other payment has
  # that one. nil when it could not be linked; LockerRental::PaymentRecordsCheck reports the payment then.
  def record_in_ledger
    return ledger_entry if ledger_entry_id

    entry = PaymentLedgerEntry.record_payment(
      provider: Payments::ShopifyAdapter::PROVIDER, provider_ref: shopify_order_id, amount: amount
    )
    entry if entry && link_ledger_entry(entry)
  end

  private

  def resolution_columns(resolution, by, note)
    now = Time.current
    columns = { status: resolution, resolved_at: now, resolved_by_id: by.id, updated_at: now,
                resolution_note: note.to_s.delete("\u0000").strip.first(NOTE_MAX_LENGTH).presence }
    resolution == "refunded" ? columns.merge(reversed_at: first_reversal_time(now)) : columns
  end

  # reversed_at keeps the time the payment was first reversed (a cash payment Shopify voided before the refund).
  def first_reversal_time(now) = Arel.sql(self.class.sanitize_sql_array(["COALESCE(reversed_at, ?)", now]))

  def link_ledger_entry(entry)
    linked = self.class.where(id: id, ledger_entry_id: nil)
                 .where("NOT EXISTS (SELECT 1 FROM locker_payments other WHERE other.ledger_entry_id = ?)", entry.id)
                 .update_all(ledger_entry_id: entry.id) == 1
    @attributes.write_from_database("ledger_entry_id", entry.id) if linked
    linked
  end

  def record_reversal_in_ledger
    entry = record_in_ledger
    PaymentLedgerEntry.record_reversal(entry) if entry
  end
end
