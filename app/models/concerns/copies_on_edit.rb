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

  # update for a form: true or false like it, and a refused edit yields what was typed, unsaved and holding the errors,
  # for the form to show. It is a new object because assigning job types to the stored row would write them.
  def update_or_draft(attributes)
    refusal = refusal_of_update(attributes)
    return true unless refusal

    yield self.class.new(attributes).tap { |draft| draft.errors.merge!(refusal) }
    false
  end

  def update!(attributes)
    success = update(attributes)
    raise ActiveRecord::RecordInvalid, self unless success
    true
  end

  private

  # The errors of an update that was refused, nil when it saved.
  def refusal_of_update(attributes)
    errors unless update(attributes)
  rescue ActiveRecord::RecordInvalid => e
    e.record.errors
  end
end
