# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117210000_widen_deposit_and_membership_price_columns")

# PostgreSQL schema changes are transactional, so every example (the column types, the archive schema and the
# record tables) is rolled back, and the test database keeps the schema it had before. The test database is built
# from db/schema.rb, which already has the new types, so each example first puts the old types back as they were.
RSpec.describe WidenDepositAndMembershipPriceColumns do
  let(:connection) { ActiveRecord::Base.connection }
  let(:migration) { described_class.new }

  before do
    connection.execute("CREATE SCHEMA IF NOT EXISTS archive")
    connection.execute("ALTER TABLE key_transactions ALTER COLUMN deposit_amount TYPE numeric(5,2)")
    connection.execute("ALTER TABLE membership_tiers ALTER COLUMN internal_price TYPE numeric(8,2), " \
                       "ALTER COLUMN external_price TYPE numeric(8,2)")
    [KeyTransaction, MembershipTier].each(&:reset_column_information)
  end

  after { [KeyTransaction, MembershipTier].each(&:reset_column_information) }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { migration.public_send(direction) }
  end

  def type_of(table, column)
    connection.select_value(<<~SQL.squish)
      SELECT format_type(atttypid, atttypmod) FROM pg_attribute
      WHERE attrelid = '#{table}'::regclass AND attname = '#{column}'
    SQL
  end

  def types
    [type_of(:key_transactions, :deposit_amount), type_of(:membership_tiers, :internal_price),
     type_of(:membership_tiers, :external_price)]
  end

  def deposits = connection.select_rows("SELECT id, deposit_amount::text FROM key_transactions ORDER BY id")

  def tier_prices
    connection.select_rows("SELECT id, internal_price::text, external_price::text FROM membership_tiers ORDER BY id")
  end

  def archived(table) = connection.select_rows("SELECT * FROM archive.#{table} ORDER BY 1").map { |row| row[0..-2] }

  def deposit!(amount)
    key = create(:key, :regular_key_type, space: create(:space))
    create(:key_transaction, key: key, user: create(:user, :staff), deposit_amount: amount)
  end

  # A deposit the column holds but the model refuses (KeyTransaction allows 0 to 999.99), written in SQL.
  def stored_deposit!(amount)
    transaction = deposit!(0)
    connection.execute("UPDATE key_transactions SET deposit_amount = #{amount} WHERE id = #{transaction.id}")
    transaction
  end

  def archive_exists?(table) = connection.select_value("SELECT to_regclass('archive.#{table}')::text").present?

  let!(:deposits_before) do
    deposit!(999.99)
    deposit!(0)
    deposit!(20.5)
    deposits
  end
  let!(:tier_prices_before) do
    create(:membership_tier, internal_price: 25, external_price: 999_999.99)
    create(:membership_tier, internal_price: 0, external_price: 12.25)
    tier_prices
  end

  describe "#up" do
    it "stores the deposit and the tier prices as numeric(10,2) with every value, default and NOT NULL kept" do
      expect(types).to eq(["numeric(5,2)", "numeric(8,2)", "numeric(8,2)"])

      migrate(:up)

      expect(types).to eq(["numeric(10,2)"] * 3)
      expect(deposits).to eq(deposits_before)
      expect(tier_prices).to eq(tier_prices_before)
      tier = connection.columns(:membership_tiers).find { |column| column.name == "internal_price" }
      expect([tier.null, tier.default]).to eq([false, "0.0"])
    end

    it "copies every row's old value, with its row id, to the record tables" do
      migrate(:up)

      expect(archived(:key_transaction_deposit_amounts).map { |id, amount| [id.to_i, amount.to_d.to_s("F")] })
        .to eq(deposits_before.map { |id, amount| [id, amount.to_d.to_s("F")] })
      expect(archived(:membership_tier_prices).size).to eq(2)
      expect(type_of("archive.key_transaction_deposit_amounts", :deposit_amount)).to eq("numeric(5,2)")
      expect(type_of("archive.membership_tier_prices", :external_price)).to eq("numeric(8,2)")
    end

    it "lets the column hold a deposit of 1000.00 or more and a tier price of 1000000.00 or more" do
      migrate(:up)
      [KeyTransaction, MembershipTier].each(&:reset_column_information)

      expect(stored_deposit!(1234.56).reload.deposit_amount).to eq(BigDecimal("1234.56"))
      tier = create(:membership_tier, external_price: 1_234_567.89)
      expect(tier.reload.external_price).to eq(BigDecimal("1234567.89"))
    end
  end

  describe "#down" do
    it "puts the old types back with every value, and drops the record tables" do
      migrate(:up)

      migrate(:down)

      expect(types).to eq(["numeric(5,2)", "numeric(8,2)", "numeric(8,2)"])
      expect(deposits).to eq(deposits_before)
      expect(tier_prices).to eq(tier_prices_before)
      expect(archive_exists?(:key_transaction_deposit_amounts)).to be(false)
      expect(archive_exists?(:membership_tier_prices)).to be(false)
    end

    it "stops with the count, changing nothing, when a deposit written since does not fit numeric(5,2)" do
      migrate(:up)
      KeyTransaction.reset_column_information
      stored_deposit!(1000)

      expect { migrate(:down) }
        .to raise_error(/1 value\(s\) of key_transactions.deposit_amount do not fit numeric\(5,2\)/)
      expect(types).to eq(["numeric(10,2)"] * 3)
      expect(archive_exists?(:key_transaction_deposit_amounts)).to be(true)
    end

    it "stops with the count, changing nothing, when a tier price written since does not fit numeric(8,2)" do
      migrate(:up)
      MembershipTier.reset_column_information
      create(:membership_tier, internal_price: 1_000_000)

      expect { migrate(:down) }.to raise_error(/1 value\(s\) of membership_tiers.internal_price do not fit/)
      expect(types).to eq(["numeric(10,2)"] * 3)
      expect(archive_exists?(:membership_tier_prices)).to be(true)
    end
  end
end
