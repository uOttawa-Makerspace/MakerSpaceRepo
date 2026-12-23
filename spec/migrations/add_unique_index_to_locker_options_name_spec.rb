# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261223110000_add_unique_index_to_locker_options_name")

# CREATE INDEX CONCURRENTLY cannot run in a transaction, so this spec runs outside the transactional wrapper.
# It drops the index to create duplicates, rebuilds it afterwards and removes the rows it made.
RSpec.describe AddUniqueIndexToLockerOptionsName do
  self.use_transactional_tests = false

  let(:conn) { ActiveRecord::Base.connection }
  let(:index) { described_class::INDEX_NAME }
  let!(:first_id) { (LockerOption.maximum(:id) || 0) + 1 }

  before { conn.execute("DROP INDEX IF EXISTS #{index}") }

  after do
    LockerOption.where(id: first_id..).delete_all
    migrate(:up) unless found
  end

  def found = conn.indexes(:locker_options).find { |i| i.name == index }

  def migrate(direction = :up)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
    PooledStatements.reset
  end

  def insert(name, value)
    LockerOption.new(name: name, value: value).tap { |option| option.save!(validate: false) }.id
  end

  def rows = conn.select_rows("SELECT * FROM locker_options WHERE id >= #{first_id} ORDER BY id")

  it "refuses while a setting is stored twice, naming it and its ids, and changes nothing" do
    ids = [insert("lockers_enabled", "t"), insert("lockers_enabled", "f")]
    insert("locker_product_link", nil)
    before_rows = rows

    expect { migrate }.to raise_error(UniqueIndexGuard::DuplicatesFound,
                                      /locker_options has 1 group.*name=lockers_enabled -> ids #{ids.join(",")}\b/m)

    expect(found).to be_nil
    expect(rows).to eq(before_rows)
  end

  it "builds a valid unique index on the name, is safe to run again, and removes it on down" do
    insert("lockers_enabled", "t")
    insert("locker_product_link", nil)
    before_rows = rows

    migrate
    migrate

    expect(found).to have_attributes(unique: true, columns: %w[name])
    expect(found).to be_valid
    expect { insert("lockers_enabled", "f") }.to raise_error(ActiveRecord::RecordNotUnique)
    migrate(:down)
    expect(found).to be_nil
    expect(rows).to eq(before_rows)
  end
end
