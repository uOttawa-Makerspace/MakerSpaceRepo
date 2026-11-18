# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261118130100_create_sub_space_booking_status_settlements")

# DDL is transactional in PostgreSQL, so each example runs the migration inside the example's transaction.
RSpec.describe CreateSubSpaceBookingStatusSettlements do
  let(:connection) { ActiveRecord::Base.connection }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
  end

  def table? = connection.table_exists?(:sub_space_booking_status_settlements)

  it "goes down by dropping the empty table, and up creates it without a foreign key" do
    migrate(:down)
    expect(table?).to be(false)

    migrate(:up)
    expect(table?).to be(true)
    expect(connection.foreign_keys(:sub_space_booking_status_settlements)).to be_empty
  end

  it "refuses to go down while the table has rows, and changes nothing" do
    connection.execute(<<~SQL.squish)
      INSERT INTO sub_space_booking_status_settlements (sub_space_booking_id, old_status, new_status, settled_at)
      VALUES (1, 'pending', 'approved', now())
    SQL

    expect { migrate(:down) }.to raise_error(/1 record\(s\).*Nothing was changed/m)
    expect(table?).to be(true)
  end
end
