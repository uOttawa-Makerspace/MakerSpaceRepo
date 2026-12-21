# Editing a row keeps the old one: it is marked deleted and renamed "<name> (copy <unix time>)", and the edit is
# saved as a new row. Rows that point at the old one (tasks, task options) keep it, so an order made before the edit
# keeps the prices it was made with. An update that only sets is_deleted changes the row itself. Both writes are in
# one transaction: a refused edit returns false with the errors on the row (nothing is written), and an invalid copy
# raises and rolls the old row's change back.
module CopiesOnEdit
  extend ActiveSupport::Concern

  def update(attributes)
    transaction do
      return super(attributes) if attributes.keys.map(&:to_s) == ["is_deleted"]

      dup_record = dup
      # A refused retirement of the old row (false, errors on self) ends the edit before any copy is saved.
      return false unless super(is_deleted: true, name: "#{name} (copy #{Time.now.to_i})")

      dup_record.assign_attributes(attributes)
      dup_record.is_deleted = false
      dup_record.save!
      dup_record
    end
  end

  def update!(attributes)
    success = update(attributes)
    raise ActiveRecord::RecordInvalid, self unless success
    true
  end
end
