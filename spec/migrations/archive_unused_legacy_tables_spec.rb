# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261116200000_archive_unused_legacy_tables")

# PostgreSQL schema changes are transactional, so every example (the legacy tables it builds, the archive schema and
# the moves) is rolled back, and the test database keeps the schema it had before.
RSpec.describe ArchiveUnusedLegacyTables do
  include LegacyArchivedTables

  let(:connection) { ActiveRecord::Base.connection }
  let(:user) { create(:user, :regular_user) }
  let(:job_type) { create(:job_type) }
  let(:group) { create(:job_service_group, job_type: job_type) }
  let(:service) { create(:job_service, job_service_group: group) }
  let(:option) { JobOption.create!(name: "Polish", fee: 2) }
  let(:order) { JobOrder.create!(user: user, job_type: job_type) }
  let(:task) { JobTask.create!(job_order: order, job_type: job_type, job_service: service, title: "Main Task") }

  before { create_legacy_archived_tables! }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
    CcMoney.reset_column_information
  end

  def insert(table, attrs)
    stamps = %w[created_at updated_at].select { |c| connection.column_exists?(table, c) }.index_with { Time.current }
    row = stamps.merge(attrs)
    returning = connection.column_exists?(table, :id) ? " RETURNING id" : ""
    connection.select_value(<<~SQL.squish + returning)
      INSERT INTO #{table} (#{row.keys.join(', ')}) VALUES (#{row.values.map { |v| connection.quote(v) }.join(', ')})
    SQL
  end

  def count(table) = connection.select_value("SELECT COUNT(*) FROM #{table}").to_i

  def blob(name = "part.stl") = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("solid"), filename: name)

  def attach(record, name, file)
    ActiveStorage::Attachment.create!(record: record, name: name, blob: file).id
  end

  def foreign_key_names
    connection.select_values("SELECT conname FROM pg_constraint WHERE contype = 'f' ORDER BY 1")
  end

  # A user row removed by hand, its orders and money rows first: the app never destroys an account.
  def delete_row_and_what_it_owns(account)
    account.job_orders.destroy_all
    account.cc_moneys.destroy_all
    account.delete
  end

  # Legacy rows, each with its copy in the new tables, as the earlier copies and repairs left them.
  def legacy_rows!
    print_order = insert("print_orders", user_id: user.id, order_type: 0)
    order.update_columns(legacy_print_order_id: print_order)
    rule = insert("price_rules", cc: 20, title: "Old rule")
    code = insert("discount_codes", code: "OLD", user_id: user.id, price_rule_id: rule)
    cc = create(:cc_money, user: user, cc: -20)
    connection.execute("UPDATE cc_moneys SET discount_code_id = #{code} WHERE id = #{cc.id}")
    JobTaskOption.create!(job_task: task, job_option: option)
    insert("job_order_options", job_order_id: order.id, job_option_id: option.id)
    cc
  end

  it "moves every legacy table into the archive schema with its rows, and down moves it back with its keys" do
    cc = legacy_rows!
    keys = foreign_key_names
    before = described_class::TABLES.index_with { |t| count(t) }

    migrate(:up)

    described_class::TABLES.each { |t| expect(connection.table_exists?(t)).to be(false), t }
    expect(described_class::TABLES.index_with { |t| count("archive.#{t}") }).to eq(before)
    expect(connection.column_exists?(:cc_moneys, :discount_code_id)).to be(false)
    expect(connection.select_rows("SELECT cc_money_id, discount_code_id FROM archive.cc_money_discount_codes"))
      .to eq([[cc.id, connection.select_value("SELECT id FROM archive.discount_codes")]])
    expect(count("archive.dropped_foreign_keys")).to eq(10)
    expect(foreign_key_names).to include(*connection.select_values(<<~SQL))
      SELECT conname FROM pg_constraint WHERE conrelid = 'archive.discount_codes'::regclass AND contype = 'f'
    SQL

    migrate(:down)

    expect(described_class::TABLES.index_with { |t| count(t) }).to eq(before)
    expect(foreign_key_names).to eq(keys)
    expect(cc.reload.attributes["discount_code_id"]).to eq(connection.select_value("SELECT id FROM discount_codes"))
    expect(connection.select_value("SELECT COUNT(*) FROM pg_namespace WHERE nspname = 'archive'")).to eq(0)
  end

  it "goes up again after down, to the same state" do
    legacy_rows!
    migrate(:up)
    archived = described_class::TABLES.index_with { |t| count("archive.#{t}") }
    migrate(:down)

    migrate(:up)

    expect(described_class::TABLES.index_with { |t| count("archive.#{t}") }).to eq(archived)
  end

  it "lets a user referenced by an archived discount code be deleted, and keeps the archived row" do
    legacy_rows!
    owner = user
    migrate(:up)

    delete_row_and_what_it_owns(owner)

    expect(User.exists?(owner.id)).to be(false)
    expect(connection.select_value("SELECT user_id FROM archive.discount_codes")).to eq(owner.id)
  end

  it "leaves every file attachment row in place" do
    shared = blob
    attach(order, "user_files", shared)
    attach(task, "user_files", shared)

    expect { migrate(:up) }.not_to(change { ActiveStorage::Attachment.order(:id).pluck(:id, :record_type, :record_id, :blob_id) })
  end

  it "lets a job order with an archived option row be deleted, and keeps the row" do
    legacy_rows!
    migrate(:up)

    order.destroy!

    expect(JobOrder.exists?(order.id)).to be(false)
    expect(count("archive.job_order_options")).to eq(1)
  end

  it "stops, changing nothing, when a print order has no imported job order" do
    insert("print_orders", user_id: user.id, order_type: 0)

    expect { migrate(:up) }.to raise_error(/nothing was archived: print orders with no job order of that legacy_print_order_id: 1/)
    expect(connection.table_exists?(:print_orders)).to be(true)
    expect(connection.select_value("SELECT COUNT(*) FROM pg_namespace WHERE nspname = 'archive'")).to eq(0)
  end

  it "stops when an order option is on none of the order's tasks" do
    insert("job_order_options", job_order_id: order.id, job_option_id: option.id)
    task

    expect { migrate(:up) }.to raise_error(/order options with no task option of that option on the order: 1/)
  end

  it "stops when an old quote's service, option or type extra has no copy on the order" do
    quote = insert("job_order_quotes", service_fee: 10)
    order.update_columns(job_order_quote_id: quote)
    insert("job_order_quote_services", job_order_quote_id: quote, job_service_id: service.id, per_unit: 1, quantity: 1)
    insert("job_order_quote_options", job_order_quote_id: quote, job_option_id: option.id, amount: 3)
    insert("job_order_quote_type_extras", job_order_quote_id: quote, job_type_extra_id: JobTypeExtra.create!(name: "Rush").id,
                                          price: 5)

    expect { migrate(:up) }.to raise_error(
      /old quote services of an order with no quoted task for that service: 1; .*option: 1; .*of that price: 1/
    )
  end

  it "archives an old quote that belongs to no order as it is" do
    insert("job_order_quotes", service_fee: 10)

    migrate(:up)

    expect(count("archive.job_order_quotes")).to eq(1)
  end

  it "bounds its lock waits in both directions" do
    statements = capture_queries(ignore: [], cached: true) do
      migrate(:up)
      migrate(:down)
    end

    expect(statements.grep(/\ASET LOCAL lock_timeout = '5s'\z/).size).to eq(2)
    expect(statements.first).to eq("SET LOCAL lock_timeout = '5s'")
  end

  it "fails going down, naming the key, when a row an archived row referenced was deleted since" do
    legacy_rows!
    migrate(:up)
    delete_row_and_what_it_owns(user)

    expect { migrate(:down) }.to raise_error(ActiveRecord::InvalidForeignKey, /discount_codes/)
  end
end
