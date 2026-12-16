# frozen_string_literal: true

require "rails_helper"

# db/schema.rb has to carry the database's own functions and triggers, or a database built from it would lack them.
RSpec.describe SchemaDumperTriggers do
  let(:connection) { ActiveRecord::Base.connection }
  let(:dump) do
    StringIO.new.tap { |stream| ActiveRecord::SchemaDumper.dump(ActiveRecord::Base.connection_pool, stream) }.string
  end

  it "writes the ledger's append-only function and triggers after the tables, as SQL to run again" do
    function = dump.index("CREATE OR REPLACE FUNCTION public.payment_ledger_entries_append_only()")

    expect(function).to be > dump.index('create_table "payment_ledger_entries"')
    expect(dump).to include("  execute <<~'SQL'\n    CREATE TRIGGER payment_ledger_entries_no_change BEFORE DELETE OR UPDATE")
    expect(dump.index("CREATE TRIGGER payment_ledger_entries_no_truncate")).to be > function
    expect(dump).to end_with("  SQL\nend\n")
  end

  it "leaves out the functions extensions own, and aggregates" do
    connection.execute("CREATE AGGREGATE schema_dumper_spec_sum (integer) (SFUNC = int4pl, STYPE = integer)")

    expect(dump).not_to match(/FUNCTION public\.(similarity|unaccent)\(/)
    expect(dump).not_to include("schema_dumper_spec_sum")
  end

  it "orders overloads of one function by their argument types" do
    %w[text integer].each do |type|
      connection.execute("CREATE FUNCTION schema_dumper_spec_f(#{type}) RETURNS integer LANGUAGE sql AS 'SELECT 1'")
    end

    expect(dump.index("schema_dumper_spec_f(integer)")).to be < dump.index("schema_dumper_spec_f(text)")
  end

  it "matches the checked-in schema, function and trigger SQL included" do
    schema = File.read(Rails.root.join("db/schema.rb"))
    definitions = connection.select_values(<<~SQL.squish)
      SELECT pg_get_functiondef('payment_ledger_entries_append_only()'::regprocedure)
      UNION ALL
      SELECT pg_get_triggerdef(oid) FROM pg_trigger WHERE tgrelid = 'payment_ledger_entries'::regclass AND NOT tgisinternal
    SQL

    expect(definitions.size).to eq(3)
    definitions.each { |sql| expect(schema).to include(sql.strip.gsub(/^(?=.)/, "    ")) }
    expect(schema).to include(dump[dump.index("  execute <<~'SQL'\n    CREATE OR REPLACE FUNCTION")..])
  end

  it "matches the checked-in schema, the text search configurations included" do
    schema = File.read(Rails.root.join("db/schema.rb"))
    configurations = dump[/^  execute <<~'SQL'\n    DO \$\$\n.*?(?=^  create_table)/m]

    expect(configurations).to include("public.english_unaccent", "public.french_unaccent")
    expect(schema).to include(configurations)
  end

  # A generated column or index that names a text search configuration needs it before the tables.
  describe "text search configurations" do
    let(:mappings_sql) do
      <<~SQL.squish
        SELECT c.cfgparser::int, m.maptokentype, m.mapseqno, m.mapdict::regdictionary::text
        FROM pg_ts_config c JOIN pg_ts_config_map m ON m.mapcfg = c.oid
        WHERE c.cfgname = 'schema_dumper_spec_ts' ORDER BY 2, 3
      SQL
    end

    before do
      connection.execute("CREATE TEXT SEARCH CONFIGURATION public.schema_dumper_spec_ts (COPY = pg_catalog.english)")
      connection.execute(<<~SQL.squish)
        ALTER TEXT SEARCH CONFIGURATION public.schema_dumper_spec_ts
        ALTER MAPPING FOR word, hword WITH public.unaccent, pg_catalog.english_stem
      SQL
    end

    def dumped_block
      dump[/^  execute <<~'SQL'\n    DO \$\$\n(?:    .*\n)*?.*schema_dumper_spec_ts.*\n(?:    .*\n)*?  SQL\n/]
    end

    def dumped_sql
      dumped_block.lines[1..-2].map { |line| line.delete_prefix("    ") }.join
    end

    it "writes each one after the extensions and before the first table" do
      block = dump.index(dumped_block)

      expect(block).to be > dump.index('enable_extension "unaccent"')
      expect(block).to be < dump.index("create_table")
    end

    it "rebuilds the same parser and mappings, and running it again changes nothing" do
      before = connection.select_rows(mappings_sql)
      sql = dumped_sql
      connection.execute("DROP TEXT SEARCH CONFIGURATION public.schema_dumper_spec_ts")

      connection.execute(sql)
      expect(connection.select_rows(mappings_sql)).to eq(before)

      connection.execute(sql)
      expect(connection.select_rows(mappings_sql)).to eq(before)
    end
  end
end
