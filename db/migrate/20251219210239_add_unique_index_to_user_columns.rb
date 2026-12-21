class AddUniqueIndexToUserColumns < ActiveRecord::Migration[7.2]
  def change
    # This used to run a task that merged duplicate users first. That task has been retired (it had already run in
    # production). If duplicates still exist, creating the unique indexes below fails with an error and changes nothing.
    # Case-normalized index to speed up searches and prevent future duplicates
    add_index :users, 'LOWER(email)', unique: true, name: 'index_users_on_lowercase_email'
    add_index :users, 'LOWER(username)', unique: true, name: 'index_users_on_lowercase_username'
  end
end
