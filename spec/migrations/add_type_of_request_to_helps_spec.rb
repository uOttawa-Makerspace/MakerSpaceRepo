# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261222100000_add_type_of_request_to_helps")

# DDL is transactional in the test database, so each example takes the column off first and the rollback restores
# the real schema afterwards.
RSpec.describe AddTypeOfRequestToHelps do
  let(:connection) { ActiveRecord::Base.connection }
  let(:types) { ["General question", "Technical issue", "Feature request", "Other"] }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
    Help.reset_column_information
  end

  def saved_row
    connection.select_value(<<~SQL.squish)
      INSERT INTO helps (name, subject, source, created_at, updated_at)
      VALUES ('Pat', 'A long enough subject', 'help_page', '2026-03-11', '2026-03-12') RETURNING id
    SQL
  end

  def rows = connection.select_all("SELECT * FROM helps ORDER BY id").to_a

  def write_type(value, id)
    connection.transaction(requires_new: true) do
      connection.execute("UPDATE helps SET type_of_request = #{connection.quote(value)} WHERE id = #{id.to_i}")
    end
  end

  before { migrate(:down) }

  it "adds a nullable column with no default, and changes no saved row" do
    saved_row
    before = rows
    migrate(:up)

    column = connection.columns(:helps).find { |c| c.name == "type_of_request" }
    expect(column).to have_attributes(type: :string, null: true, default: nil)
    expect(rows).to eq(before.map { |row| row.merge("type_of_request" => nil) })
  end

  it "lets the database hold each of the four types or none, and no other value" do
    id = saved_row
    migrate(:up)

    (types + [nil]).each { |value| expect { write_type(value, id) }.not_to raise_error }
    ["", "general question", "Something else"].each do |value|
      expect { write_type(value, id) }.to raise_error(ActiveRecord::CheckViolation, /helps_type_of_request_check/)
    end
  end

  it "rolls back to the columns, checks and rows there were, and runs again" do
    saved_row
    columns = connection.columns(:helps).map(&:name)
    checks = connection.check_constraints(:helps).map(&:name)
    before = rows
    migrate(:up)
    migrate(:down)

    expect(connection.columns(:helps).map(&:name)).to eq(columns)
    expect(connection.check_constraints(:helps).map(&:name)).to eq(checks)
    expect(rows).to eq(before)
    expect { migrate(:up) }.not_to raise_error
  end

  it "refuses to roll back while a request has a type, changing nothing" do
    id = saved_row
    migrate(:up)
    write_type("Other", id)
    before = rows

    expect { migrate(:down) }.to raise_error(described_class::RequestTypesRecorded, /1 rows/)
    expect(rows).to eq(before)
  end
end
