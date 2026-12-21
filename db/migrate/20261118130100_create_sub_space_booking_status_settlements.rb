# frozen_string_literal: true

# The record of every status `bookings:status_check[apply]` settles: the booking, the status it held, the status it
# was given (its booking_statuses row's) and when. Written in the same statement as the change, before the booking
# row is updated, so each change can be put back by hand. The table is a history: no foreign key, so it outlives a
# deleted booking, and the app never deletes its rows. `down` refuses while the table has rows; export it first.
class CreateSubSpaceBookingStatusSettlements < ActiveRecord::Migration[8.1]
  def up
    create_table :sub_space_booking_status_settlements do |t|
      t.bigint :sub_space_booking_id, null: false, index: { name: "index_status_settlements_on_sub_space_booking_id" }
      t.string :old_status, null: false
      t.string :new_status, null: false
      t.datetime :settled_at, null: false
    end
  end

  def down
    recorded = select_value("SELECT count(*) FROM sub_space_booking_status_settlements").to_i
    if recorded.positive?
      raise "sub_space_booking_status_settlements holds #{recorded} record(s) of settled booking statuses; export " \
            "the table (for example with COPY ... TO) and clear it before rolling back. Nothing was changed"
    end

    drop_table :sub_space_booking_status_settlements
  end
end
