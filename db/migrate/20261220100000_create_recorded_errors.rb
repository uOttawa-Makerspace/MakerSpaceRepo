# A short log of the unexpected errors users were shown a reference for (the code on the error page, in a flash
# message or in a JSON error), so an admin can look a reference up in the app (RecordedError). It holds no
# request parameters, bodies, headers, cookies or IP addresses, and rows are kept 30 days. The table is new and
# holds no existing data; rolling back drops the table (and so the log).
class CreateRecordedErrors < ActiveRecord::Migration[8.1]
  def change
    create_table :recorded_errors do |t|
      t.string :reference, null: false
      t.string :request_id, null: false
      t.string :error_class, null: false
      t.string :message, null: false
      t.string :source, null: false
      t.string :http_method, null: false
      t.string :path, null: false
      t.references :user, type: :integer, foreign_key: { on_delete: :nullify }
      t.boolean :handled, null: false
      t.datetime :occurred_at, null: false
      t.index :reference
      t.index :occurred_at
    end
  end
end
