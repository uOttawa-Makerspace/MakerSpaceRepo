# frozen_string_literal: true

class Repository
  # A make is a repository whose make_id points at the repository it was built from. Uses
  # Repository::Reputable#move_members_reputation, so Repository includes Reputable too.
  module Makeable
    extend ActiveSupport::Concern

    # What the maker gains for a make (and loses again when it is deleted).
    MAKE_REPUTATION = 15

    # Saves this new make of +original+ together with copies of the original's categories and equipment, the
    # original's make count and the maker's reputation. All of it is stored or none of it: a refused step raises
    # (ActiveRecord::RecordInvalid for a record, a database error for a counter) and the whole save rolls back.
    # Nothing of the original changes except its make count.
    def save_as_make_of!(original)
      transaction do
        save!
        copy_categories_and_equipment_from!(original)
        original.increment!(:make)
        move_members_reputation(MAKE_REPUTATION)
      end
    end

    private

    def copy_categories_and_equipment_from!(original)
      original.categories.each do |category|
        Category.create!(name: category.name, repository_id: id, category_option_id: category.category_option_id)
      end
      original.equipments.each { |equipment| Equipment.create!(name: equipment.name, repository_id: id) }
    end
  end
end
