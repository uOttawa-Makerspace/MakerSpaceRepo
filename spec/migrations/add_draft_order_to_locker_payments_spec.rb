# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261116140000_add_draft_order_to_locker_payments")

# DDL is transactional in the test database: each example takes the migration off first, and the rollback restores
# the real schema afterwards.
RSpec.describe AddDraftOrderToLockerPayments do
  let(:connection) { ActiveRecord::Base.connection }
  let(:rental) { create(:locker_rental, :active) }

  before { migrate(:down) }

  after { LockerPayment.reset_column_information }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
    LockerPayment.reset_column_information
  end

  def column_names = connection.columns(:locker_payments).map(&:name)

  def insert(order_id, hold_reason: "rental_cancelled", draft: nil)
    columns = "locker_rental_id, shopify_order_id, paid_at, status, hold_reason, created_at, updated_at"
    values = "#{rental.id}, '#{order_id}', now(), 'held', #{connection.quote(hold_reason)}, now(), now()"
    if draft
      columns += ", shopify_draft_order_id"
      values += ", #{connection.quote(draft)}"
    end
    connection.transaction(requires_new: true) do
      connection.execute("INSERT INTO locker_payments (#{columns}) VALUES (#{values})")
    end
  end

  def count = connection.select_value("SELECT COUNT(*) FROM locker_payments").to_i

  it "adds the column and keeps every existing row unchanged" do
    insert("1")
    migrate(:up)

    expect(column_names).to include("shopify_draft_order_id")
    expect(count).to eq(1)
    expect(connection.select_rows("SELECT hold_reason, shopify_draft_order_id FROM locker_payments")).to eq([["rental_cancelled", nil]])
    expect(connection.index_exists?(:locker_payments, :shopify_draft_order_id, name: described_class::INDEX)).to be(true)
  end

  it "accepts the checkout_void hold reason only once migrated, and still refuses an unknown one" do
    expect { insert("2", hold_reason: "checkout_void") }.to raise_error(ActiveRecord::StatementInvalid, /#{described_class::HOLD_REASON_CHECK}/)
    migrate(:up)
    insert("3", hold_reason: "checkout_void", draft: "gid://shopify/DraftOrder/1")
    expect { insert("4", hold_reason: "lost") }.to raise_error(ActiveRecord::StatementInvalid, /#{described_class::HOLD_REASON_CHECK}/)
    expect(count).to eq(1)
  end

  it "refuses down, changing nothing, while a payment records a draft or a checkout_void hold" do
    migrate(:up)
    insert("5", draft: "gid://shopify/DraftOrder/2")

    expect { migrate(:down) }.to raise_error(described_class::DraftOrdersRecorded, /holds 1 rows/)
    expect(column_names).to include("shopify_draft_order_id")
    expect(count).to eq(1)
  end

  it "refuses down while payments the app recorded through a draft are there, keeping them" do
    migrate(:up)
    awaiting = create(:locker_rental, :await_payment)
    awaiting.record_payment(shopify_order_id: "8", draft_gid: "gid://shopify/DraftOrder/8")
    cancelled = create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) }
    cancelled.record_payment(shopify_order_id: "9")
    before_rows = connection.select_rows("SELECT shopify_order_id, status, hold_reason, shopify_draft_order_id FROM locker_payments ORDER BY id")

    expect { migrate(:down) }.to raise_error(described_class::DraftOrdersRecorded, /holds 1 rows/)
    expect(connection.select_rows("SELECT shopify_order_id, status, hold_reason, shopify_draft_order_id FROM locker_payments ORDER BY id"))
      .to eq(before_rows)
    expect(before_rows).to eq([["8", "applied", nil, "gid://shopify/DraftOrder/8"], ["9", "held", "rental_cancelled", nil]])
  end

  it "removes the column, its index and the wider check on down, keeping every row" do
    migrate(:up)
    insert("6")
    migrate(:down)

    expect(column_names).not_to include("shopify_draft_order_id")
    expect(connection.index_exists?(:locker_payments, :shopify_draft_order_id, name: described_class::INDEX)).to be(false)
    expect { insert("7", hold_reason: "checkout_void") }.to raise_error(ActiveRecord::StatementInvalid, /#{described_class::HOLD_REASON_CHECK}/)
    expect(count).to eq(1)
  end
end
