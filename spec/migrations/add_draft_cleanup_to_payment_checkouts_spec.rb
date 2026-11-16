# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261115170000_add_draft_cleanup_to_payment_checkouts")

# DDL is transactional in the test database: each example takes the migration off first, and the rollback restores
# the real schema afterwards.
RSpec.describe AddDraftCleanupToPaymentCheckouts do
  let(:connection) { ActiveRecord::Base.connection }
  let(:columns) { %w[cleanup_status cleanup_queued_at cleanup_attempted_at] }

  before { migrate(:down) }

  after { PaymentCheckout.reset_column_information }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
    PaymentCheckout.reset_column_information
  end

  def column_names = connection.columns(:payment_checkouts).map(&:name)

  def insert(status:, provider_id: "gid://shopify/DraftOrder/#{rand(1_000_000)}", cleanup: nil, queued: cleanup && "now()", reference_id: rand(1_000_000))
    connection.transaction(requires_new: true) do
      connection.execute(<<~SQL.squish)
        INSERT INTO payment_checkouts (reference_type, reference_id, provider, provider_id, status, cleanup_status, cleanup_queued_at,
                                       created_at, updated_at)
        VALUES ('LockerRental', #{reference_id}, 'shopify', #{connection.quote(provider_id)}, '#{status}', #{connection.quote(cleanup)},
                #{queued || 'NULL'}, now(), now())
      SQL
    end
  end

  def count = connection.select_value("SELECT COUNT(*) FROM payment_checkouts").to_i

  it "adds the columns and keeps every existing row unchanged, with no cleanup" do
    2.times do |i|
      connection.execute(<<~SQL.squish)
        INSERT INTO payment_checkouts (reference_type, reference_id, provider, provider_id, status, created_at, updated_at)
        VALUES ('LockerRental', #{i + 1}, 'shopify', #{i.zero? ? "'gid://shopify/DraftOrder/1'" : 'NULL'}, '#{i.zero? ? 'void' : 'open'}', now(), now())
      SQL
    end
    migrate(:up)

    expect(column_names).to include(*columns)
    expect(count).to eq(2)
    expect(connection.select_values("SELECT cleanup_status FROM payment_checkouts")).to all(be_nil)
  end

  it "allows a cleanup only on a void checkout with a draft and a queue time, or a paid one whose draft was found paid" do
    migrate(:up)
    insert(status: "void", cleanup: "pending")
    insert(status: "void", cleanup: "deleted")
    insert(status: "paid", cleanup: "paid")
    expect(count).to eq(3)

    [
      [{ status: "void", cleanup: "lost" }, AddDraftCleanupToPaymentCheckouts::STATUS_CHECK],
      [{ status: "open", cleanup: "pending" }, AddDraftCleanupToPaymentCheckouts::SUBJECT_CHECK],
      [{ status: "paid", cleanup: "deleted" }, AddDraftCleanupToPaymentCheckouts::SUBJECT_CHECK],
      [{ status: "void", cleanup: "pending", provider_id: nil }, AddDraftCleanupToPaymentCheckouts::SUBJECT_CHECK],
      [{ status: "void", cleanup: "pending", queued: "NULL" }, AddDraftCleanupToPaymentCheckouts::SUBJECT_CHECK]
    ].each do |attributes, check|
      expect { insert(**attributes) }.to raise_error(ActiveRecord::StatementInvalid, /#{check}/)
    end
    expect(count).to eq(3)
  end

  it "refuses down, changing nothing, while a cleanup is recorded" do
    migrate(:up)
    insert(status: "void", cleanup: "gone")

    expect { migrate(:down) }.to raise_error(AddDraftCleanupToPaymentCheckouts::CleanupsRecorded, /holds 1 draft cleanups/)
    expect(column_names).to include(*columns)
    expect(count).to eq(1)
  end

  it "removes the columns and constraints on down, keeping every row" do
    migrate(:up)
    insert(status: "void")
    migrate(:down)

    expect(column_names).not_to include(*columns)
    expect(connection.check_constraints(:payment_checkouts).map(&:name))
      .not_to include(described_class::STATUS_CHECK, described_class::SUBJECT_CHECK)
    expect(connection.index_exists?(:payment_checkouts, :id, name: described_class::PENDING_INDEX)).to be(false)
    expect(count).to eq(1)
  end
end
