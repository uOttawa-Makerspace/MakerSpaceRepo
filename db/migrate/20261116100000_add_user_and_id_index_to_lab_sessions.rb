require Rails.root.join("lib/concurrent_index_builder")

# A profile shows where its user last signed in: the user's newest lab session (User#location,
# lab_sessions ORDER BY id DESC LIMIT 1). With only the user_id index, PostgreSQL walks the primary key
# backwards from the newest session of anyone until it meets one of the user's, which reads tens of
# thousands of rows for a user with many sessions who has not signed in lately. This index answers it
# directly. Additive: the user_id index is kept.
class AddUserAndIdIndexToLabSessions < ActiveRecord::Migration[8.1]
  include ConcurrentIndexBuilder
  disable_ddl_transaction!

  def up
    add_index_concurrently :lab_sessions, %i[user_id id], name: "index_lab_sessions_on_user_id_and_id"
  end

  def down
    remove_index :lab_sessions, name: "index_lab_sessions_on_user_id_and_id", algorithm: :concurrently, if_exists: true
  end
end
