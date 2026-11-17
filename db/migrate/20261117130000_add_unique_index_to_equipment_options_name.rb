# frozen_string_literal: true

require Rails.root.join("lib/unique_index_guard")

# An equipment option name is stored once, matched exactly (case and spaces included) as repository saves look
# options up. Until now nothing stopped two saves at the same moment from adding the same name twice. If a name is
# already stored more than once, the migration stops, changing nothing, and lists the rows; it never changes or
# removes rows. `down` only drops the index.
class AddUniqueIndexToEquipmentOptionsName < ActiveRecord::Migration[8.1]
  include UniqueIndexGuard
  disable_ddl_transaction!

  INDEX_NAME = "index_equipment_options_on_name"

  def up
    add_unique_index_concurrently :equipment_options, :name, name: INDEX_NAME
  end

  def down
    remove_unique_index_concurrently :equipment_options, name: INDEX_NAME
  end
end
