class EquipmentOption < ApplicationRecord
  validates :name, presence: true, uniqueness: true
  scope :show_options, -> { order(Arel.sql("lower(name) ASC")).all }

  # Each name gets an option unless one already exists, matched exactly (case and spaces included). A name that
  # another save adds at the same moment is stored once: the unique index refuses the second row.
  def self.add_missing(names)
    (names.uniq - where(name: names).pluck(:name)).each { |name| create(name: name) }
  end

  private

  # A save that loses a race for a name runs in its own savepoint, so an enclosing transaction stays usable, and
  # reports the same error as a failed uniqueness validation (the name index is the table's only unique one).
  def create_or_update(...)
    transaction(requires_new: true) { super }
  rescue ActiveRecord::RecordNotUnique
    errors.add(:name, :taken)
    false
  end
end
