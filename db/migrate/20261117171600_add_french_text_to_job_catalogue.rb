# frozen_string_literal: true

# The job order catalogue (job types, service groups, services and options) can carry French
# names and texts beside the English ones, which stay in the existing columns. Additive: nullable
# columns of the same type as their English twin, with no default and no backfill; a blank French
# value shows the English one.
class AddFrenchTextToJobCatalogue < ActiveRecord::Migration[8.1]
  COLUMNS = {
    job_types: { name_fr: :string, description_fr: :text, comments_fr: :text, file_description_fr: :text },
    job_service_groups: { name_fr: :string, description_fr: :text },
    job_services: { name_fr: :string, description_fr: :text },
    job_options: { name_fr: :string, description_fr: :text }
  }.freeze

  # Raised by #down while a catalogue row has a French value: dropping the columns would lose it.
  class FrenchTextRecorded < StandardError; end

  def up
    COLUMNS.each do |table, columns|
      columns.each { |column, type| add_column table, column, type }
    end
  end

  # Refuses while any row has a non-blank French value, naming the counts; otherwise drops only
  # the new columns.
  def down
    recorded = COLUMNS.filter_map do |table, columns|
      count = select_value(<<~SQL.squish).to_i
        SELECT COUNT(*) FROM #{table} WHERE #{columns.keys.map { |column| "btrim(#{column}) <> ''" }.join(' OR ')}
      SQL
      "#{table} #{count}" if count.positive?
    end
    if recorded.any?
      raise FrenchTextRecorded,
            "rows with a French text: #{recorded.join(', ')}; export them before rolling back, nothing was changed"
    end

    COLUMNS.each do |table, columns|
      columns.each_key { |column| remove_column table, column }
    end
  end
end
