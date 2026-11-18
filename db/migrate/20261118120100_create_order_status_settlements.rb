# frozen_string_literal: true

# The record of each shop order `rake orders:status_check[apply]` settled as completed: archive.order_status_settlements
# (order id, the status and order_status_id before, the new status, when). The task writes the record row
# before it changes the order, in the same transaction, so every change it made can be undone from the table.
# Adds a table and changes no existing row. The order id is a plain column with no foreign key, so the record
# outlives an order deleted later.
#
# The archive schema is the one 20261116200000 (ArchiveUnusedLegacyTables) created; it is created here too if it is
# missing. db/schema.rb lists only the public schema, so the table is not in it; see doc/maintenance.md.
#
# down drops the table only while it is empty, and otherwise stops, changing nothing, so no record is lost.
class CreateOrderStatusSettlements < ActiveRecord::Migration[8.1]
  TABLE = "archive.order_status_settlements"

  def up
    execute "CREATE SCHEMA IF NOT EXISTS archive"
    execute <<~SQL.squish
      CREATE TABLE #{TABLE} (
        id bigserial PRIMARY KEY,
        order_id bigint NOT NULL,
        previous_status varchar NOT NULL,
        previous_order_status_id integer,
        new_status varchar NOT NULL,
        settled_at timestamp(6) NOT NULL DEFAULT now()
      )
    SQL
    execute "CREATE INDEX index_order_status_settlements_on_order_id ON #{TABLE} (order_id)"
  end

  def down
    count = select_value("SELECT count(*) FROM #{TABLE}").to_i
    if count.positive?
      raise ActiveRecord::IrreversibleMigration,
            "#{TABLE} records #{count} settled order status(es); export them first, nothing was changed"
    end

    execute "DROP TABLE #{TABLE}"
  end
end
