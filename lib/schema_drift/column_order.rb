# frozen_string_literal: true

module SchemaDrift
  # Where a column stands in its table is no difference of structure: add_column appends it, and a schema file
  # may have it elsewhere.
  module ColumnOrder
    TABLE = /^  create_table "([^"]+)".*?^  end\n/m
    COLUMN = /\A    t\.(?!index |check_constraint |unique_constraint |exclusion_constraint )\w+ "([^"]+)"/

    # `schema` with the columns of each table in the order `model` has them, those `model` does not have last. Only
    # column lines move, and no line changes, so what still differs from `model` is a difference of structure.
    def self.like(model, schema)
      names = model.to_enum(:scan, TABLE).to_h { [ Regexp.last_match(1), columns(Regexp.last_match(0)) ] }
      schema.gsub(TABLE) { |table| reorder(table.lines, names.fetch(Regexp.last_match(1), [])) }
    end

    def self.columns(table)
      table.lines.filter_map { |line| line[COLUMN, 1] }
    end

    def self.reorder(lines, names)
      known, others = lines.grep(COLUMN).partition { |line| names.include?(line[COLUMN, 1]) }
      moved = known.sort_by { |line| names.index(line[COLUMN, 1]) } + others
      lines.map { |line| line.match?(COLUMN) ? moved.shift : line }.join
    end
  end
end
