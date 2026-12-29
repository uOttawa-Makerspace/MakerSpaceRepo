require Rails.root.join("lib/unique_index_guard")

# A locker setting is stored once, enforced by the database. The model-level uniqueness check cannot stop two
# requests on a fresh database from each creating the row of a setting, after which saving that setting is refused.
#
# If a setting is already stored twice the migration stops and names it and its rows; it never changes or removes
# a row (which value stays is a decision for a person).
class AddUniqueIndexToLockerOptionsName < ActiveRecord::Migration[8.1]
  include UniqueIndexGuard
  disable_ddl_transaction!

  INDEX_NAME = "index_locker_options_on_name".freeze

  def up
    add_unique_index_concurrently :locker_options, :name,
                                  name: INDEX_NAME,
                                  remedy: "Keep one row of each setting, the one holding the value in use, " \
                                          "then run the migration again"
  end

  def down
    remove_unique_index_concurrently :locker_options, name: INDEX_NAME
  end
end
