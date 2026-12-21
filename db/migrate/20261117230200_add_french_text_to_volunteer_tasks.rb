# frozen_string_literal: true

# Volunteer tasks can carry a French title and description beside the English ones, which stay in
# title and description. Additive: nullable columns of the same type as their English twin, with no
# default (unlike the English columns' "") and no backfill; a blank French value shows the English one.
class AddFrenchTextToVolunteerTasks < ActiveRecord::Migration[8.1]
  COLUMNS = { title_fr: :string, description_fr: :text }.freeze

  # Raised by #down while a task has a French value: dropping the columns would lose it.
  class FrenchTextRecorded < StandardError; end

  def up
    COLUMNS.each { |column, type| add_column :volunteer_tasks, column, type }
  end

  # Refuses while any task has a non-blank French value, naming the count; otherwise drops only the
  # new columns.
  def down
    recorded = select_value(<<~SQL.squish).to_i
      SELECT COUNT(*) FROM volunteer_tasks WHERE #{COLUMNS.keys.map { |column| "btrim(#{column}) <> ''" }.join(' OR ')}
    SQL
    if recorded.positive?
      raise FrenchTextRecorded,
            "volunteer_tasks holds #{recorded} rows with a French text; export them before rolling back, " \
            "nothing was changed"
    end

    COLUMNS.each_key { |column| remove_column :volunteer_tasks, column }
  end
end
