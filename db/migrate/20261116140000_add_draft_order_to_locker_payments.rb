# frozen_string_literal: true

# A locker payment records the Shopify draft order it was paid through (shopify_draft_order_id), when the order names
# it, and may be held with the reason 'checkout_void': it was paid through a checkout that had been voided, so it is
# not applied to the rental. Additive: a new nullable column, its index, and a hold-reason check that accepts one more
# value; no existing row changes.
class AddDraftOrderToLockerPayments < ActiveRecord::Migration[8.1]
  HOLD_REASON_CHECK = "locker_payments_hold_reason_check"
  OLD_REASONS = %w[renter_ineligible rental_cancelled not_activatable already_paid].freeze
  NEW_REASONS = [*OLD_REASONS, "checkout_void"].freeze
  INDEX = "index_locker_payments_on_shopify_draft_order_id"

  # Raised by #down while a payment holds what the migration added: rolling back would lose it.
  class DraftOrdersRecorded < StandardError; end

  def up
    add_column :locker_payments, :shopify_draft_order_id, :string
    add_index :locker_payments, :shopify_draft_order_id, name: INDEX
    replace_hold_reason_check(NEW_REASONS)
  end

  # Refuses while any payment records a draft order or is held as checkout_void: dropping the column, or the
  # narrower check, would lose them.
  def down
    recorded = select_value(<<~SQL.squish).to_i
      SELECT COUNT(*) FROM locker_payments WHERE shopify_draft_order_id IS NOT NULL OR hold_reason = 'checkout_void'
    SQL
    if recorded.positive?
      raise DraftOrdersRecorded,
            "locker_payments holds #{recorded} rows with a draft order or a checkout_void hold; export them before rolling back, " \
            "nothing was changed"
    end

    replace_hold_reason_check(OLD_REASONS)
    remove_index :locker_payments, name: INDEX
    remove_column :locker_payments, :shopify_draft_order_id
  end

  private

  def replace_hold_reason_check(reasons)
    remove_check_constraint :locker_payments, name: HOLD_REASON_CHECK
    add_check_constraint :locker_payments, "hold_reason IS NULL OR hold_reason IN (#{reasons.map { |r| quote(r) }.join(', ')})",
                         name: HOLD_REASON_CHECK
  end
end
