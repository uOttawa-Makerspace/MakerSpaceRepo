# frozen_string_literal: true

# Ids for specs that need a row id they choose themselves. They come from the
# table's id sequence, which is never rolled back between examples, so no later
# insert (auto-numbered or explicit) can be handed the same id.
module SequenceIds
  # +count+ ascending ids that belong to no row. Pass them as `id:` to create rows, or leave
  # them unused to stand for a row that does not exist.
  def reserve_ids(model, count = 1)
    connection = model.connection
    sequence = connection.select_value("SELECT pg_get_serial_sequence(#{connection.quote(model.table_name)}, #{connection.quote(model.primary_key)})")
    connection.select_values("SELECT nextval(#{connection.quote(sequence)}) FROM generate_series(1, #{count.to_i})").map(&:to_i).sort
  end

  def reserve_id(model) = reserve_ids(model).first
end

RSpec.configure { |config| config.include SequenceIds }
