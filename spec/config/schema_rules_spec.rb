# frozen_string_literal: true

require "rails_helper"

# Rules every table follows, read from PostgreSQL's catalog of the test database (db/schema.rb as loaded). What
# broke a rule when the rule was written is listed in spec/config/schema_rules.yml with a reason; a new case fails
# here, and so does a line that no longer matches anything, so the list only gets shorter ("Schema checks" in
# doc/maintenance.md).
module SchemaRules
  LIST = Rails.root.join("spec/config/schema_rules.yml")

  # The polymorphic references of the app's models: the id points into the table its type column names, so it has no
  # key. A column is exempt only by being listed here, not by having a type column beside it.
  POLYMORPHIC = %w[
    action_text_rich_texts.record_id
    active_storage_attachments.record_id
    payment_checkouts.reference_id
  ].freeze

  # The app's tables: not those of Rails' own bookkeeping or of an extension.
  TABLES = <<~SQL
    SELECT c.oid, c.relname FROM pg_class c
    WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
      AND c.relname NOT IN ('schema_migrations', 'ar_internal_metadata')
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = c.oid AND d.deptype = 'e')
  SQL

  COLUMNS = <<~SQL
    SELECT t.oid, t.relname, a.attname, a.attnum, a.attnotnull, a.atttypid::regtype::text AS type
    FROM tables t JOIN pg_attribute a ON a.attrelid = t.oid
    WHERE a.attnum > 0 AND NOT a.attisdropped
  SQL

  # Each index with what one key column of it is (column or expression, operator class, collation, order).
  INDEXES = <<~SQL
    SELECT t.relname, c.relname AS name, i.indrelid, i.indisunique, i.indisprimary, c.relam,
           coalesce(pg_get_expr(i.indpred, i.indrelid), '') AS predicate,
           ARRAY(SELECT concat_ws(' ', pg_get_indexdef(i.indexrelid, k, false), i.indclass[k - 1],
                                  i.indcollation[k - 1], i.indoption[k - 1])
                 FROM generate_series(1, i.indnkeyatts) k ORDER BY k) AS keys,
           ARRAY(SELECT pg_get_indexdef(i.indexrelid, k, false)
                 FROM generate_series(i.indnkeyatts + 1, i.indnatts) k ORDER BY k) AS included,
           i.indkey, i.indnkeyatts, i.indisvalid
    FROM tables t JOIN pg_index i ON i.indrelid = t.oid JOIN pg_class c ON c.oid = i.indexrelid
  SQL

  module_function

  # What breaks the rule today, as "table" or "table.column" (or "table.index").
  def breaking(rule)
    ActiveRecord::Base.connection.select_values(<<~SQL)
      WITH tables AS (#{TABLES}), columns AS (#{COLUMNS}), indexes AS (#{INDEXES})
      SELECT * FROM (#{SCHEMA_RULES.fetch(rule)[:sql]}) AS found(name) ORDER BY name
    SQL
  end

  # The list's lines for a rule as { name => reason }. A table may be given once with its columns:
  # table: { reason: "...", columns: [a, b] }.
  def listed(rule)
    list.fetch(rule, {}).to_h.flat_map do |name, line|
      next [ [ name, line ] ] unless line.is_a?(Hash)

      line.fetch("columns").map { |column| [ "#{name}.#{column}", line["reason"] ] }
    end.to_h
  end

  def list
    YAML.safe_load_file(LIST)
  end

  # What is wrong between what breaks a rule and its list, as sentences; nil when they agree.
  def complaint(rule, found, listed)
    [
      new_cases(rule, found - listed.keys),
      stale_lines(rule, listed.keys - found),
      unexplained(listed.select { |_, reason| reason.to_s.strip.empty? }.keys)
    ].compact.join("\n").presence
  end

  def new_cases(rule, names)
    "New: #{names.join(', ')}. #{SCHEMA_RULES.fetch(rule)[:advice]}" if names.any?
  end

  def stale_lines(rule, names)
    return if names.empty?

    "Listed in spec/config/schema_rules.yml under #{rule} but no longer so: #{names.join(', ')}. Delete the line."
  end

  def unexplained(names)
    "Listed without a reason: #{names.join(', ')}." if names.any?
  end
end

# Every rule: the query that names what breaks it (over tables, columns and indexes above), and what to do about a
# new case.
SCHEMA_RULES = {
  "primary_key" => {
    title: "every table has a primary key",
    advice: "Give the table a primary key (create_table without id: false, or primary_key: for a link table).",
    sql: <<~SQL
      SELECT t.relname FROM tables t
      WHERE NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = t.oid AND k.contype = 'p')
    SQL
  },
  "foreign_key_index" => {
    title: "every foreign key has an index that starts with its columns",
    advice: "Add an index that starts with the column (add_reference does it; on a table with rows use " \
            "algorithm: :concurrently). A partial index counts only with WHERE column IS NOT NULL.",
    sql: <<~SQL
      SELECT t.relname || '.' || string_agg(c.attname, ',' ORDER BY c.attnum)
      FROM pg_constraint k
      JOIN tables t ON t.oid = k.conrelid
      JOIN columns c ON c.oid = k.conrelid AND c.attnum = ANY (k.conkey)
      WHERE k.contype = 'f' AND NOT EXISTS (
        SELECT 1 FROM indexes i
        WHERE i.indrelid = k.conrelid AND i.indisvalid AND i.indnkeyatts >= cardinality(k.conkey)
          AND k.conkey <@ (i.indkey::smallint[])[0:cardinality(k.conkey) - 1]
          AND (i.predicate = '' OR (cardinality(k.conkey) = 1 AND i.predicate = (
            SELECT format('(%I IS NOT NULL)', a.attname) FROM columns a
            WHERE a.oid = k.conrelid AND a.attnum = k.conkey[1])))
      )
      GROUP BY t.relname, k.oid
    SQL
  },
  "foreign_key" => {
    title: "every integer column that ends in _id has a foreign key",
    advice: "Add a foreign key (add_foreign_key, or foreign_key: true on the reference). A reference a model " \
            "declares polymorphic goes in SchemaRules::POLYMORPHIC in this file; a column that must keep the id of " \
            "a row that may be gone is listed with that reason.",
    sql: <<~SQL
      SELECT c.relname || '.' || c.attname FROM columns c
      WHERE c.attname LIKE '%\\_id' AND c.type IN ('smallint', 'integer', 'bigint')
        AND NOT EXISTS (SELECT 1 FROM pg_constraint k
                        WHERE k.conrelid = c.oid AND k.contype = 'f' AND c.attnum = ANY (k.conkey))
        AND c.relname || '.' || c.attname NOT IN (#{SchemaRules::POLYMORPHIC.map { |name| "'#{name}'" }.join(', ')})
    SQL
  },
  "foreign_key_type" => {
    title: "no foreign key column is narrower than, or of another kind than, the key it points to",
    advice: "Give the column the type of the key it points to (t.references ..., type: :integer for an old " \
            "table with integer keys); a wider integer is fine.",
    sql: <<~SQL
      SELECT source.relname || '.' || source.attname
      FROM pg_constraint k
      CROSS JOIN LATERAL unnest(k.conkey, k.confkey) AS pair(source, target)
      JOIN columns source ON source.oid = k.conrelid AND source.attnum = pair.source
      JOIN pg_attribute target ON target.attrelid = k.confrelid AND target.attnum = pair.target
      WHERE k.contype = 'f' AND source.type <> target.atttypid::regtype::text
        AND NOT coalesce(array_position(ARRAY['smallint', 'integer', 'bigint'], source.type) >
                         array_position(ARRAY['smallint', 'integer', 'bigint'], target.atttypid::regtype::text), FALSE)
    SQL
  },
  "redundant_index" => {
    title: "no index is the start of another index of its table, or the same as another",
    advice: "Drop it, or do not add it: the other index already answers what it would.",
    # btree indexes with the same predicate. A unique index is redundant only beside a unique one on the same
    # columns; of two that are alike, the one that is not the primary key, then the later name, is named.
    sql: <<~SQL
      SELECT a.relname || '.' || a.name FROM indexes a
      WHERE EXISTS (
        SELECT 1 FROM indexes b
        WHERE b.indrelid = a.indrelid AND b.name <> a.name AND b.relam = a.relam AND b.predicate = a.predicate
          AND b.indisvalid AND b.keys[1:cardinality(a.keys)] = a.keys AND a.included <@ b.included
          AND (cardinality(b.keys) = cardinality(a.keys)
               OR (NOT a.indisunique AND a.relam = (SELECT oid FROM pg_am WHERE amname = 'btree')))
          AND (NOT a.indisunique OR b.indisunique)
          AND (cardinality(b.keys) > cardinality(a.keys) OR a.indisunique <> b.indisunique
               OR (b.indisprimary, a.name) > (a.indisprimary, b.name))
      )
    SQL
  },
  "not_validated" => {
    title: "no constraint is left NOT VALID and no index invalid",
    advice: "Validate the constraint (validate_foreign_key, validate_check_constraint) in the same release, or " \
            "drop the invalid index and build it again.",
    sql: <<~SQL
      SELECT t.relname || '.' || k.conname FROM tables t
      JOIN pg_constraint k ON k.conrelid = t.oid WHERE NOT k.convalidated
      UNION ALL
      SELECT relname || '.' || name FROM indexes WHERE NOT indisvalid
    SQL
  },
  "boolean_not_null" => {
    title: "a boolean column is NOT NULL",
    advice: "Add the column with null: false and a default; an empty boolean is a third answer.",
    sql: "SELECT relname || '.' || attname FROM columns WHERE type = 'boolean' AND NOT attnotnull"
  },
  "timestamps_not_null" => {
    title: "created_at and updated_at are NOT NULL",
    advice: "Use t.timestamps, which is NOT NULL.",
    sql: "SELECT relname || '.' || attname FROM columns " \
         "WHERE attname IN ('created_at', 'updated_at') AND NOT attnotnull"
  },
  "no_float" => {
    title: "no column is a float",
    advice: "Use decimal (with precision and scale) or an integer of cents: a float does not hold 0.1.",
    sql: "SELECT relname || '.' || attname FROM columns WHERE type IN ('real', 'double precision')"
  },
  "unique_link" => {
    title: "a table that only links two rows holds each pair once",
    advice: "Add a unique index over the two columns (or make them the primary key).",
    sql: <<~SQL
      SELECT c.relname FROM columns c
      GROUP BY c.oid, c.relname
      HAVING count(*) = 2 AND bool_and(c.attname LIKE '%\\_id')
        AND NOT EXISTS (
          SELECT 1 FROM indexes i
          WHERE i.indrelid = c.oid AND i.indisunique AND i.indisvalid AND i.predicate = ''
            AND (i.indkey::smallint[])[0:i.indnkeyatts - 1] <@ array_agg(c.attnum)
        )
    SQL
  }
}.freeze

RSpec.describe "Schema rules" do
  SCHEMA_RULES.each do |rule, definition|
    it definition[:title] do
      complaint = SchemaRules.complaint(rule, SchemaRules.breaking(rule), SchemaRules.listed(rule))

      expect(complaint).to be_nil, -> { complaint }
    end
  end

  it "has a rule for every section of the list" do
    expect(SchemaRules.list.keys - SCHEMA_RULES.keys).to eq([])
  end

  it "exempts from the foreign key rule exactly the references the models declare polymorphic" do
    Rails.application.eager_load!
    declared = ActiveRecord::Base.descendants.reject(&:abstract_class?).flat_map do |model|
      model.reflect_on_all_associations(:belongs_to).select(&:polymorphic?)
           .map { |reference| "#{model.table_name}.#{reference.foreign_key}" }
    end

    expect(declared.uniq).to match_array(SchemaRules::POLYMORPHIC)
  end

  # Made-up tables, rolled back with the example, to show that each query finds what it should and only that.
  describe "the queries" do
    def sql(statements)
      ActiveRecord::Base.connection.execute(statements)
    end

    def found(rule)
      SchemaRules.breaking(rule).grep(/\Arule_/)
    end

    before do
      sql(<<~SQL)
        CREATE TABLE rule_parents (id bigint PRIMARY KEY, code text NOT NULL UNIQUE);
        CREATE TABLE rule_small_parents (id integer PRIMARY KEY);
      SQL
    end

    it "finds a table without a primary key" do
      sql("CREATE TABLE rule_keyless (name text)")

      expect(found("primary_key")).to eq([ "rule_keyless" ])
    end

    it "finds a foreign key without an index, and does not take a narrower partial index for one" do
      sql(<<~SQL)
        CREATE TABLE rule_children (id bigint PRIMARY KEY, a bigint REFERENCES rule_parents,
          b bigint REFERENCES rule_parents, c bigint REFERENCES rule_parents, d bigint REFERENCES rule_parents,
          e bigint REFERENCES rule_parents);
        CREATE INDEX ON rule_children (b) WHERE b IS NOT NULL;
        CREATE INDEX ON rule_children (c) WHERE c > 0;
        CREATE INDEX ON rule_children (d, a);
        CREATE INDEX ON rule_children (id, e);
      SQL

      expect(found("foreign_key_index")).to eq(%w[rule_children.a rule_children.c rule_children.e])
    end

    it "finds an _id column without a foreign key, also beside a type column, but not a text one" do
      sql(<<~SQL)
        CREATE TABLE rule_children (id bigint PRIMARY KEY, parent_id bigint REFERENCES rule_parents,
          other_id integer, owner_id bigint, owner_type text, shop_id text)
      SQL

      expect(found("foreign_key")).to eq(%w[rule_children.other_id rule_children.owner_id])
    end

    it "finds a foreign key column narrower than its key, or of another kind, not a wider one" do
      sql(<<~SQL)
        CREATE TABLE rule_children (narrow integer REFERENCES rule_parents, wide bigint REFERENCES rule_small_parents,
          same bigint REFERENCES rule_parents, other varchar REFERENCES rule_parents (code))
      SQL

      expect(found("foreign_key_type")).to eq(%w[rule_children.narrow rule_children.other])
    end

    it "finds an index another one makes needless, and leaves those that do something of their own" do
      sql(<<~SQL)
        CREATE TABLE rule_rows (id bigint PRIMARY KEY, a int, b int, c int, d text);
        CREATE INDEX start_of_ab ON rule_rows (a);
        CREATE INDEX ab ON rule_rows (a, b);
        CREATE INDEX ab_again ON rule_rows (a, b);
        CREATE INDEX beside_unique ON rule_rows (b);
        CREATE UNIQUE INDEX unique_b ON rule_rows (b);
        CREATE UNIQUE INDEX unique_bc ON rule_rows (b, c);
        CREATE INDEX on_primary_key ON rule_rows (id);
        CREATE INDEX c_descending ON rule_rows (c DESC);
        CREATE INDEX c_then_a ON rule_rows (c, a);
        CREATE INDEX part_of_a ON rule_rows (a) WHERE b > 0;
        CREATE INDEX lower_d ON rule_rows (lower(d));
        CREATE INDEX plain_d ON rule_rows (d);
        CREATE INDEX lower_d_c ON rule_rows (lower(d), c);
      SQL

      expect(found("redundant_index")).to eq(
        %w[rule_rows.ab_again rule_rows.beside_unique rule_rows.lower_d rule_rows.on_primary_key rule_rows.start_of_ab]
      )
    end

    it "finds a constraint left NOT VALID and an invalid index" do
      sql(<<~SQL)
        CREATE TABLE rule_rows (id bigint PRIMARY KEY, a int);
        ALTER TABLE rule_rows ADD CONSTRAINT rule_positive CHECK (a > 0) NOT VALID;
        CREATE INDEX broken ON rule_rows (a);
        UPDATE pg_index SET indisvalid = FALSE WHERE indexrelid = 'broken'::regclass;
      SQL

      expect(found("not_validated")).to eq(%w[rule_rows.broken rule_rows.rule_positive])
    end

    it "finds nullable booleans and timestamps, and floats" do
      sql(<<~SQL)
        CREATE TABLE rule_rows (flag boolean, sure boolean NOT NULL, created_at timestamp,
          updated_at timestamp NOT NULL, price real, mean double precision, amount numeric)
      SQL

      expect(found("boolean_not_null")).to eq([ "rule_rows.flag" ])
      expect(found("timestamps_not_null")).to eq([ "rule_rows.created_at" ])
      expect(found("no_float")).to eq(%w[rule_rows.mean rule_rows.price])
    end

    it "finds a link table whose pair may repeat" do
      sql(<<~SQL)
        CREATE TABLE rule_repeats (a_id bigint, b_id bigint);
        CREATE TABLE rule_partial (a_id bigint, b_id bigint);
        CREATE UNIQUE INDEX ON rule_partial (a_id, b_id) WHERE a_id > 0;
        CREATE TABLE rule_pairs (a_id bigint, b_id bigint, PRIMARY KEY (a_id, b_id));
        CREATE TABLE rule_one_each (a_id bigint UNIQUE, b_id bigint);
      SQL

      expect(found("unique_link")).to eq(%w[rule_partial rule_repeats])
    end

    it "says what to do about a new case, and which line to delete" do
      complaint = SchemaRules.complaint("no_float", %w[a.new a.old], { "a.old" => "", "a.gone" => "once" })

      expect(complaint).to include("New: a.new. Use decimal", "no longer so: a.gone", "without a reason: a.old")
    end
  end
end
