# frozen_string_literal: true

module SchemaDrift
  # Databases made for one check and dropped with it. Only a database made here is ever written to or dropped.
  # Each call connects through a connection handler of its own, so the caller's connections stay as they are.
  class Scratch
    def self.open(config, migrations_path)
      scratch = new(config, migrations_path)
      begin
        yield scratch
      ensure
        scratch.drop_all
      end
    end

    # What the names of all databases made for the test database `database` start with, so that those a killed run
    # left can be told from another run's. With the 16 characters that follow, a name is at most the 63 PostgreSQL
    # keeps.
    def self.prefix(database)
      "#{database.last(40)}_drift_"
    end

    def initialize(config, migrations_path)
      @prefix = self.class.prefix(config.symbolize_keys.fetch(:database))
      @config = config.symbolize_keys.except(:database, :migrations_paths)
      @migrations_path = migrations_path
      @created = []
    end

    # A new database holding the schema file `schema` (an empty one for nil), and its name.
    def create(schema = nil)
      name = "#{@prefix}#{SecureRandom.hex(8)}"
      connected("postgres") { |connection| connection.create_database(name) }
      @created << name
      load_schema(name, schema) if schema
      name
    end

    def create_schemas(name, schemas)
      connected(name) { |connection| schemas.each { |schema| connection.create_schema(schema) } }
    end

    def dump(name)
      connected(name) do
        stream = StringIO.new
        ActiveRecord::SchemaDumper.dump(ActiveRecord::Base.connection_pool, stream)
        stream.string
      end
    end

    # A dump as loading it and dumping again writes it: PostgreSQL spells some check constraints differently once
    # they have been through a schema file, so two structures are compared in this form.
    def normalize(schema)
      name = create(schema)
      begin
        dump(name)
      ensure
        drop(name)
      end
    end

    # Loading a schema file marks every migration file as run; those the check is to run are unmarked again.
    def forget(name, versions)
      connected(name) do
        table = ActiveRecord::Base.connection_pool.schema_migration
        # an empty database, for a base without the schema file, has no table of versions yet
        table.create_table
        versions.each { |version| table.delete_version(version.to_s) }
      end
    end

    # direction is :up or :down
    def migrate(name, direction, version)
      connected(name) { ActiveRecord::Base.connection_pool.migration_context.run(direction, version) }
    end

    # One database that cannot be dropped does not keep the others.
    def drop_all
      @created.dup.each do |name|
        drop(name)
      rescue StandardError => e
        report_left_database(name, e)
      end
    end

    private

    def report_left_database(name, error)
      # not warn: it prints nothing when Ruby warnings are off (RUBYOPT=-W0, as in CI)
      $stderr << "schema-drift: could not drop the scratch database #{name}: #{error.message}\n"
    end

    def drop(name)
      connected("postgres") { |connection| connection.drop_database(name) }
      @created.delete(name)
    end

    def load_schema(name, schema)
      Tempfile.create([ "schema", ".rb" ]) do |file|
        file.write(schema)
        file.close
        connected(name) { load(file.path) }
      end
    end

    def connected(database)
      previous = ActiveRecord::Base.connection_handler
      verbose = ActiveRecord::Migration.verbose
      handler = ActiveRecord::ConnectionAdapters::ConnectionHandler.new
      begin
        ActiveRecord::Base.connection_handler = handler
        ActiveRecord::Migration.verbose = false
        settings = @config.merge(database: database, migrations_paths: [ @migrations_path ])
        ActiveRecord::Base.establish_connection(settings)
        yield ActiveRecord::Base.lease_connection
      ensure
        disconnect(handler, previous, verbose)
      end
    end

    def disconnect(handler, previous, verbose)
      handler.clear_all_connections!
      ActiveRecord::Base.connection_handler = previous
      ActiveRecord::Migration.verbose = verbose
      # a model a migration used keeps the columns it saw
      ActiveRecord::Base.descendants.each(&:reset_column_information)
    end
  end
end
