# frozen_string_literal: true

# A query without ORDER BY gets its rows in whatever order Postgres reads them. For a table scan that is storage
# order, which changes as rows are updated and the space of deleted rows is reused, so a spec that relies on it
# passes or fails by chance. store_rows_newest_first stores a table's rows again, newest (highest id) first, in a
# fresh empty table file, and makes the rest of the example read tables by scanning them, so every unordered read
# of that table comes back newest first. A spec uses it to prove that the code orders the rows itself.
# TRUNCATE is transactional in Postgres: the example's rollback brings the table back as it was. It is refused for a
# table that others reference; there, update the row that must come last and call read_rows_in_stored_order.
module StoredRowOrder
  def store_rows_newest_first(table)
    connection = ActiveRecord::Base.connection
    quoted = connection.quote_table_name(table)
    connection.execute("CREATE TEMPORARY TABLE stored_row_order_copy ON COMMIT DROP AS SELECT * FROM #{quoted}")
    connection.execute("TRUNCATE #{quoted}")
    connection.execute("INSERT INTO #{quoted} SELECT * FROM stored_row_order_copy ORDER BY id DESC")
    read_rows_in_stored_order
  end

  # Makes the rest of the example read tables by scanning them, not through an index.
  def read_rows_in_stored_order
    %w[enable_indexscan enable_indexonlyscan enable_bitmapscan].each do |setting|
      ActiveRecord::Base.connection.execute("SET LOCAL #{setting} = off")
    end
  end
end

RSpec.configure { |config| config.include StoredRowOrder }
