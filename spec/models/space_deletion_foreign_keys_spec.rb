# frozen_string_literal: true

require "rails_helper"

# Every foreign key to spaces is decided: its records keep the space from being deleted
# (Space::BLOCKING_ASSOCIATIONS), or are removed or detached with it by a rule named here.
# A new table that points at spaces fails this spec until somebody decides.
RSpec.describe Space, "foreign keys that point at it" do
  # Settings of the space, destroyed with it.
  let(:removed_with_the_space) { %i[popular_hours staff_spaces space_manager_joins staff_needed_calendars sub_spaces] }
  # The join rows of the trainings the space offers, which Rails removes for has_and_belongs_to_many.
  let(:join_rows) { %i[trainings] }
  # Admin::SpacesController sets pi_readers.space_id to null in the delete's transaction.
  let(:detached_by_the_controller) { %i[pi_readers] }
  let(:connection) { ActiveRecord::Base.connection }

  def references_to_spaces
    connection.tables.flat_map do |table|
      connection.foreign_keys(table).select { |key| key.to_table == "spaces" }.map { |key| [table, key.column] }
    end
  end

  def reference_of(name)
    association = Space.reflect_on_association(name)
    return [association.join_table, association.foreign_key.to_s] if association.macro == :has_and_belongs_to_many

    [association.klass.table_name, association.foreign_key.to_s]
  end

  it "keeps, removes or detaches the records behind every one" do
    decided = Space::BLOCKING_ASSOCIATIONS + removed_with_the_space + join_rows + detached_by_the_controller

    undecided = references_to_spaces - decided.map { |name| reference_of(name) }

    names = undecided.map { |reference| reference.join(".") }.sort

    expect(undecided).to be_empty, "not decided: #{names.join(', ')}"
  end

  it "has no space_id column without a foreign key" do
    columns = connection.tables.select { |table| connection.column_exists?(table, :space_id) }

    expect(columns - references_to_spaces.map(&:first)).to eq([])
  end

  it "removes with the space what it says it removes" do
    removed_with_the_space.each do |name|
      expect(Space.reflect_on_association(name).options[:dependent]).to eq(:destroy), name.to_s
    end
    join_rows.each do |name|
      expect(Space.reflect_on_association(name).macro).to eq(:has_and_belongs_to_many), name.to_s
    end
  end
end
