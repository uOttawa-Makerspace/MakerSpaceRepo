# frozen_string_literal: true

# For non-transactional examples. Their cleanup finds the rows they committed by id, above marks taken before
# their own setup, and not through their `let`s: a `let` whose record failed to save (the code under test refused
# it) is built again when the cleanup names it, fails again and stops the cleanup half way, leaving every row the
# setup did commit. Each worker has a test database of its own, so the rows above the marks are the example's.
#
#   before { mark_ids(LockerRental, User) } # declared above the group's let!s, so it runs first
#   after { created_since_mark(User).delete_all }
module CreatedRowsMark
  def mark_ids(*models)
    @id_marks = models.to_h { |model| [model, model.unscoped.maximum(:id) || 0] }
  end

  # Every delete here goes through this relation, so it refuses to build one on any database but a test database.
  def created_since_mark(model)
    database = ActiveRecord::Base.connection_db_config.database.to_s
    unless database.match?(/_test|test_/)
      raise "Refusing to delete rows: #{database.inspect} is not a test database."
    end

    model.unscoped.where(model.arel_table[:id].gt(@id_marks.fetch(model)))
  end

  # Deletes the rows created since the marks, in the order given: rows that point at others first. Users go with
  # the change history rows about them or by them (AdminChange), which keep a user from being deleted.
  def delete_created_since_mark(*models)
    models.each do |model|
      delete_admin_changes_of(created_since_mark(model)) if model == User
      created_since_mark(model).delete_all
    end
  end

  def delete_admin_changes_of(users)
    ids = users.select(:id)
    AdminChange.where(subject_id: ids).or(AdminChange.where(actor_id: ids)).delete_all
  end

  # Deletes the rows of the join table +table+ whose +column+ points at a row of +model+ created since the mark.
  def delete_join_rows_since_mark(table, column, model)
    join = Arel::Table.new(table)
    ActiveRecord::Base.connection.delete(
      Arel::DeleteManager.new.from(join).where(join[column].in(created_since_mark(model).select(:id).arel))
    )
  end

  # Deletes the blobs created since the marks, their stored files and their attachments, without the purge
  # callbacks of the records they are attached to.
  def delete_blobs_since_mark
    created_since_mark(ActiveStorage::Attachment).delete_all
    created_since_mark(ActiveStorage::Blob).find_each { |blob| blob.service.delete(blob.key) }
    created_since_mark(ActiveStorage::Blob).delete_all
  end
end

RSpec.configure do |config|
  config.include CreatedRowsMark
end
