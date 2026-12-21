# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# For a migration built on ValueCheckGuard (a CHECKS constant of { table => { column => values } }):
#
#   it_behaves_like "a migration adding value checks",
#                   rows: { memberships: -> { create(:membership) } },   # one saved row per table
#                   legacy: { [:users, :role] => [nil] }                  # older values the checks must accept
#
# The database refuses a value outside each list and accepts every listed value and every legacy one. The
# migration refuses, changing nothing, while a row holds an unlisted value; `down` drops only its checks.
RSpec.shared_examples "a migration adding value checks" do |rows:, legacy:|
  let(:conn) { ActiveRecord::Base.connection }
  let(:checks) { described_class::CHECKS }
  let(:row_ids) { rows.to_h { |table, make| [table, instance_exec(&make).id] } }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def write(table, column, value, id)
    conn.transaction(requires_new: true) do
      conn.execute("UPDATE #{conn.quote_table_name(table)} SET #{conn.quote_column_name(column)} = " \
                   "#{conn.quote(value)} WHERE id = #{id.to_i}")
    end
  end

  def unlisted(values) = values.first.is_a?(Integer) ? 99 : "unlisted value"

  def check_names = checks.flat_map { |table, columns| columns.keys.map { |column| "#{table}_#{column}_check" } }

  def present_checks
    conn.select_values("SELECT conname FROM pg_constraint WHERE contype = 'c' AND convalidated").to_set
  end

  it "has a row for every table it checks" do
    expect(rows.keys).to match_array(checks.keys)
  end

  it "refuses a value outside each list" do
    checks.each do |table, columns|
      columns.each do |column, values|
        expect { write(table, column, unlisted(values), row_ids.fetch(table)) }
          .to raise_error(ActiveRecord::CheckViolation, /#{table}_#{column}_check/)
      end
    end
  end

  it "accepts every listed value" do
    checks.each do |table, columns|
      columns.each do |column, values|
        values.each { |value| expect { write(table, column, value, row_ids.fetch(table)) }.not_to raise_error }
      end
    end
  end

  it "accepts the legacy values older rows hold" do
    legacy.each do |(table, column), values|
      values.each { |value| expect { write(table, column, value, row_ids.fetch(table)) }.not_to raise_error }
    end
  end

  it "refuses to run while a row holds an unlisted value, naming it, and adds no check" do
    table, columns = checks.first
    column, values = columns.first
    id = row_ids.fetch(table)
    migrate(:down)
    write(table, column, unlisted(values), id)
    before = conn.select_rows("SELECT * FROM #{conn.quote_table_name(table)} ORDER BY id")

    expect { migrate(:up) }.to raise_error(ValueCheckGuard::ValuesOutsideList,
                                           /#{table}\.#{column}: #{Regexp.escape(unlisted(values).to_s.inspect)} \(1\)/)
    expect(present_checks & check_names).to be_empty
    expect(conn.select_rows("SELECT * FROM #{conn.quote_table_name(table)} ORDER BY id")).to eq(before)
  end

  it "drops only its checks on down and adds them again on up" do
    row_ids
    others = present_checks - check_names
    migrate(:down)
    expect(present_checks).to eq(others)
    migrate(:up)
    expect(present_checks).to eq(others | check_names)
    expect { migrate(:up) }.not_to raise_error
  end
end
