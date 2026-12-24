# frozen_string_literal: true

module SchemaDrift
  # What git says about the schema files and migrations of a checkout since its merge base with another branch.
  # The working tree counts, so changes not yet committed are checked too.
  class Repository
    # schemas: those outside public that migrations write to and the schema file does not hold, each with the version
    # of the migration that first made it.
    Database = Struct.new(:schema, :migrations, :schemas)

    DATABASES = [
      # the record tables of data changes, and the retired tables
      Database.new("db/schema.rb", "db/migrate", { "archive" => 20_261_116_200_000 }),
      Database.new("db/queue_schema.rb", "db/queue_migrate", {}),
      Database.new("db/cable_schema.rb", "db/cable_migrate", {}),
      Database.new("db/cache_schema.rb", "db/cache_migrate", {})
    ].freeze

    class Error < StandardError; end

    attr_reader :root

    def initialize(root, ref)
      @root = root
      @base = git("merge-base", ref, "HEAD").strip
    end

    # Whether anything under db/ differs from the merge base.
    def db_changed?
      paths.any?
    end

    # The databases whose schema file or migrations differ from the merge base.
    def changed
      DATABASES.select do |database|
        paths.keys.any? { |path| path == database.schema || path.start_with?("#{database.migrations}/") }
      end
    end

    # The versions of the migrations the branch adds, in the order they run.
    def added_versions(database)
      added = paths.select { |path, status| status == "A" && migration?(path, database) }
      added.keys.map { |path| Integer(File.basename(path)[/\A\d+/], 10) }.sort
    end

    # The schemas to make beside the loaded schema file: not one a migration the branch adds makes itself.
    def schemas_before(database)
      versions = added_versions(database)
      database.schemas.reject { |_, made_by| versions.include?(made_by) }.keys
    end

    # Migrations of the base that the branch changed, deleted or renamed.
    def notes
      renamed_notes + altered_notes
    end

    # The schema file at the merge base, nil when the base has none.
    def base_schema(database)
      git("show", "#{@base}:#{database.schema}") unless git("ls-tree", @base, "--", database.schema).empty?
    end

    # The schema file of the working tree, nil when it is gone.
    def head_schema(database)
      path = File.join(root, database.schema)
      File.read(path) if File.exist?(path)
    end

    private

    # A database that already ran one does not run it again.
    def altered_notes
      altered = paths.reject { |_, status| status == "A" }.keys
      altered.select { |path| DATABASES.any? { |database| migration?(path, database) } }.map do |path|
        "#{path} is a migration of the base that was changed or deleted: a database that already ran it does not " \
          "run it again, so a change of structure needs a new migration."
      end
    end

    # A new version is a new migration to a database: it runs again where the old one ran.
    def renamed_notes
      gone = paths.select { |_, status| status == "D" }.keys
      paths.select { |_, status| status == "A" }.keys.filter_map do |path|
        old = gone.find { |other| renamed?(other, path) }
        "#{old} was renamed to #{path}: a database that already ran it runs it again under the new version. " \
          "Keep the old file name." if old
      end
    end

    def renamed?(old, new)
      DATABASES.any? { |database| migration?(old, database) && migration?(new, database) } &&
        File.basename(old).sub(/\A\d+/, "") == File.basename(new).sub(/\A\d+/, "")
    end

    def migration?(path, database)
      File.dirname(path) == database.migrations && File.basename(path).match?(/\A\d+_.*\.rb\z/)
    end

    # { path => "A", "M" or "D" } of everything under db/ that differs from the merge base.
    def paths
      @paths ||= begin
        tracked = git("diff", "--name-status", "--no-renames", "-z", @base, "--", "db").split("\0")
        untracked = git("ls-files", "--others", "--exclude-standard", "-z", "--", "db").split("\0")
        tracked.each_slice(2).to_h { |status, path| [ path, status ] }.merge(untracked.product([ "A" ]).to_h)
      end
    end

    def git(*args)
      out, err, status = Open3.capture3("git", *args, chdir: root)
      raise Error, "git #{args.first} failed: #{err.strip}" unless status.success?

      out
    end
  end
end
