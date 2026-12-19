# frozen_string_literal: true

# db/schema.rb does not record PostgreSQL functions or triggers, so a database built from it (test databases,
# a fresh setup) would lack them. This writes every function and trigger the app defined in the public schema at
# the end of schema.rb, as SQL that loading the schema runs again: plain functions and procedures (not aggregates
# or window functions, not those of extensions) ordered by signature, then triggers (not the internal ones behind
# foreign keys) ordered by table and name.
module SchemaDumperTriggers
  FUNCTIONS = <<~SQL.squish
    SELECT pg_get_functiondef(p.oid) FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.prokind IN ('f', 'p')
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
    ORDER BY p.oid::regprocedure::text
  SQL

  TRIGGERS = <<~SQL.squish
    SELECT pg_get_triggerdef(t.oid) FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND NOT t.tgisinternal
    ORDER BY c.relname, t.tgname
  SQL

  def trailer(stream)
    (@connection.select_values(FUNCTIONS) + @connection.select_values(TRIGGERS)).each do |sql|
      stream.puts
      stream.puts "  execute <<~'SQL'"
      stream.puts sql.strip.gsub(/^(?=.)/, "    ")
      stream.puts "  SQL"
    end
    super
  end
end

# db/schema.rb does not record text search configurations either, and a generated column or index that names one
# cannot be created without it. This writes every text search configuration the app defined in the public schema
# right after the extensions (their dictionaries, such as unaccent, come from extensions), rebuilt from the
# catalogs: the parser, then one mapping per list of dictionaries, ordered by token type. Each is created only when
# missing, so loading the schema into a database that has it already does not fail.
module SchemaDumperTextSearch
  CONFIGURATIONS = <<~SQL.squish
    WITH maps AS (
      SELECT m.mapcfg, t.alias,
             string_agg(format('%I.%I', dn.nspname, d.dictname), ', ' ORDER BY m.mapseqno) AS dictionaries
      FROM pg_ts_config_map m
      JOIN pg_ts_config c ON c.oid = m.mapcfg
      JOIN pg_ts_dict d ON d.oid = m.mapdict
      JOIN pg_namespace dn ON dn.oid = d.dictnamespace
      JOIN LATERAL ts_token_type(c.cfgparser) t ON t.tokid = m.maptokentype
      GROUP BY m.mapcfg, t.alias
    ), mappings AS (
      SELECT mapcfg, dictionaries, string_agg(alias, ', ' ORDER BY alias) AS tokens
      FROM maps GROUP BY mapcfg, dictionaries
    )
    SELECT c.cfgname,
           format('CREATE TEXT SEARCH CONFIGURATION public.%I (PARSER = %I.%I);', c.cfgname, pn.nspname, p.prsname) ||
           coalesce((SELECT string_agg(chr(10) || format('ALTER TEXT SEARCH CONFIGURATION public.%I ADD MAPPING FOR %s WITH %s;',
                                                        c.cfgname, m.tokens, m.dictionaries), '' ORDER BY m.tokens)
                     FROM mappings m WHERE m.mapcfg = c.oid), '')
    FROM pg_ts_config c
    JOIN pg_namespace n ON n.oid = c.cfgnamespace AND n.nspname = 'public'
    JOIN pg_ts_parser p ON p.oid = c.cfgparser
    JOIN pg_namespace pn ON pn.oid = p.prsnamespace
    ORDER BY c.cfgname
  SQL

  def extensions(stream)
    super
    @connection.select_rows(CONFIGURATIONS).each do |name, definition|
      stream.puts text_search_configuration(name, definition)
      stream.puts
    end
  end

  private

  def text_search_configuration(name, definition)
    guard = "IF NOT EXISTS (SELECT FROM pg_ts_config WHERE cfgname = #{@connection.quote(name)} " \
            "AND cfgnamespace = 'public'::regnamespace) THEN"
    statements = definition.lines(chomp: true).map { |line| "    #{line}" }
    body = ["DO $$", "BEGIN", "  #{guard}", *statements, "  END IF;", "END", "$$;"]
    ["  execute <<~'SQL'", *body.map { |line| "    #{line}" }, "  SQL"].join("\n")
  end
end

ActiveSupport.on_load(:active_record) { ActiveRecord::SchemaDumper.prepend(SchemaDumperTriggers) }
ActiveSupport.on_load(:active_record_postgresqladapter) do
  ActiveRecord::ConnectionAdapters::PostgreSQL::SchemaDumper.prepend(SchemaDumperTextSearch)
end
