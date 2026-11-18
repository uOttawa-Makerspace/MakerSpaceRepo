# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261118130000_add_status_to_sub_space_bookings")

# DDL is transactional in PostgreSQL, so each example takes the column off, changes the data with SQL and runs the
# migration inside the example's transaction; everything rolls back afterwards.
RSpec.describe AddStatusToSubSpaceBookings, :booking_clock do
  let(:connection) { ActiveRecord::Base.connection }
  let!(:pending) { create(:booking_status, :pending) }
  let!(:approved) { create(:booking_status, :approved) }
  let!(:declined) { create(:booking_status, :rejected) }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
    SubSpaceBooking.reset_column_information
  end

  def column
    connection.columns(:sub_space_bookings).find { |c| c.name == "status" }
  end

  def rows
    connection.select_rows("SELECT * FROM sub_space_bookings ORDER BY id")
  end

  def table_rows(table)
    connection.select_rows("SELECT * FROM #{table} ORDER BY id")
  end

  # Bookings with the three statuses, one with an old status row, in the shape before the migration (no column).
  def old_shape_bookings
    bookings = [pending, approved, declined].map { |status| create(:sub_space_booking, booking_status: status) }
    create(:sub_space_booking, :with_old_status_row, booking_status: approved)
    migrate(:down)
    bookings
  end

  it "copies each booking's status from its status row, as NOT NULL with a check" do
    bookings = old_shape_bookings

    migrate(:up)

    statuses = connection.select_rows("SELECT id, status FROM sub_space_bookings ORDER BY id").to_h
    expect(statuses.values_at(*bookings.map(&:id))).to eq(%w[pending approved declined])
    expect(column.null).to be(false)
    expect(column.default).to eq("pending")
    expect(connection.check_constraints(:sub_space_bookings).map(&:name)).to include("sub_space_bookings_status_check")
  end

  it "gives every booking the status its booking_statuses row names" do
    old_shape_bookings
    migrate(:up)

    mismatched = connection.select_value(<<~SQL.squish)
      SELECT count(*) FROM sub_space_bookings b JOIN booking_statuses s ON s.id = b.booking_status_id
      WHERE b.status <> lower(s.name)
    SQL
    expect(mismatched).to eq(0)
  end

  it "leaves the status id, the old status rows, the lookup rows and the reconciliation records as they were" do
    old_shape_bookings
    connection.execute(<<~SQL.squish)
      INSERT INTO booking_status_reconciliations (sub_space_booking_id, was_booking_status_id, now_booking_status_id, created_at)
      VALUES (1, NULL, #{approved.id}, now())
    SQL
    before = rows
    others = %w[booking_statuses sub_space_booking_statuses booking_status_reconciliations].map { |t| table_rows(t) }

    migrate(:up)

    expect(connection.select_rows("SELECT * FROM sub_space_bookings ORDER BY id").map { |row| row[0...-1] }).to eq(before)
    expect(%w[booking_statuses sub_space_booking_statuses booking_status_reconciliations].map { |t| table_rows(t) })
      .to eq(others)
  end

  it "goes down by dropping only the check and the new column" do
    old_shape_bookings
    before = rows
    migrate(:up)

    migrate(:down)

    expect(column).to be_nil
    expect(connection.check_constraints(:sub_space_bookings).map(&:name)).not_to include("sub_space_bookings_status_check")
    expect(rows).to eq(before)
  end

  it "refuses to go down while a booking's status differs from its status row, and changes nothing" do
    old_shape_bookings
    migrate(:up)
    booking = SubSpaceBooking.order(:id).first
    connection.execute("UPDATE sub_space_bookings SET status = 'declined' WHERE id = #{booking.id}")

    expect { migrate(:down) }.to raise_error(ActiveRecord::IrreversibleMigration, /1 booking\(s\).*nothing was changed/)
    expect(column).to be_present
    expect(connection.select_value("SELECT status FROM sub_space_bookings WHERE id = #{booking.id}")).to eq("declined")
  end

  it "lets a booking written without a status take the default, pending" do
    booking = create(:sub_space_booking)
    connection.execute(<<~SQL.squish)
      INSERT INTO sub_space_bookings (name, description, start_time, end_time, sub_space_id, booking_status_id, created_at, updated_at)
      VALUES ('Old code', 'D', now(), now() + interval '1 hour', #{booking.sub_space_id}, #{booking.booking_status_id}, now(), now())
    SQL

    expect(SubSpaceBooking.find_by(name: "Old code").status).to eq("pending")
  end

  it "makes the database refuse a status outside the three" do
    booking = create(:sub_space_booking)

    expect { booking.update_column(:status, "cancelled") }.to raise_error(ActiveRecord::StatementInvalid, /status_check/)
  end

  it "makes the database refuse a missing status" do
    booking = create(:sub_space_booking)

    expect { booking.update_column(:status, nil) }.to raise_error(ActiveRecord::NotNullViolation)
  end

  describe "when a booking's status cannot be mapped" do
    it "stops, naming a booking without a status id, and changes nothing" do
      bookings = old_shape_bookings
      connection.execute("UPDATE sub_space_bookings SET booking_status_id = NULL WHERE id = #{bookings[0].id}")

      expect { migrate(:up) }.to raise_error(ActiveRecord::MigrationError, /nothing was changed.*\(no status\) \(1\)/)
      expect(column).to be_nil
    end

    it "stops, naming a booking whose status row has another name, and changes nothing" do
      bookings = old_shape_bookings
      other = BookingStatus.create!(name: "Cancelled")
      connection.execute("UPDATE sub_space_bookings SET booking_status_id = #{other.id} WHERE id = #{bookings[1].id}")

      expect { migrate(:up) }.to raise_error(ActiveRecord::MigrationError, /nothing was changed.*Cancelled \(1\)/)
      expect(column).to be_nil
    end
  end
end
