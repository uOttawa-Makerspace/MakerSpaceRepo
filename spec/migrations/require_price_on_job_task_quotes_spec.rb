require "rails_helper"
require Rails.root.join("db/migrate/20261118100000_require_price_on_job_task_quotes")

# DDL is transactional in the test database, so each example puts the column back to its
# nullable state first and the rollback restores the real schema afterwards.
RSpec.describe RequirePriceOnJobTaskQuotes do
  let(:connection) { ActiveRecord::Base.connection }
  let(:job_task) { create(:job_task) }

  before do
    connection.change_column_null(:job_task_quotes, :price, true)
    JobTaskQuote.reset_column_information
  end

  # Writes the row directly: the model refuses a quote without a price, and these examples need one.
  def insert_quote(price)
    row = { job_task_id: job_task.id, price: price, created_at: Time.current, updated_at: Time.current }
    JobTaskQuote.insert_all!([row]) # rubocop:disable Rails/SkipsModelValidations -- inserts a row the constraint under test rejects
  end

  def migrate(direction = :up)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def not_null?
    !connection.columns(:job_task_quotes).find { |c| c.name == "price" }.null
  end

  def check_exists?
    connection.check_constraint_exists?(:job_task_quotes, name: described_class::CHECK_NAME)
  end

  it "refuses while quotes have no price, naming the count, and keeps every row" do
    insert_quote(nil)
    insert_quote(nil)
    insert_quote(12.5)

    expect { migrate }.to raise_error(RuntimeError, /2 job_task_quotes rows have no price\. Nothing was changed/)
    expect(not_null?).to be(false)
    expect(check_exists?).to be(false)
    expect(JobTaskQuote.count).to eq(3)
    expect(JobTaskQuote.where(price: nil).count).to eq(2)
  end

  it "makes the database refuse a quote without a price afterwards, leaving no check behind" do
    insert_quote(12.5)
    migrate

    expect(not_null?).to be(true)
    expect(check_exists?).to be(false)
    expect(JobTaskQuote.pluck(:price)).to eq([BigDecimal("12.5")])
    expect { connection.transaction(requires_new: true) { insert_quote(nil) } }.to raise_error(ActiveRecord::NotNullViolation)
  end

  it "rolls back to a nullable column, and runs again" do
    insert_quote(12.5)
    migrate
    migrate(:down)

    expect(not_null?).to be(false)
    expect(check_exists?).to be(false)
    expect { insert_quote(nil) }.not_to raise_error
    expect(JobTaskQuote.count).to eq(2)

    JobTaskQuote.where(price: nil).delete_all
    expect { migrate }.not_to raise_error
    expect(not_null?).to be(true)
  end
end
