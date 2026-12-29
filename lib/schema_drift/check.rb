# frozen_string_literal: true

module SchemaDrift
  # One database of the repository: runs the branch's new migrations one by one on the base's schema, each up,
  # down and up again, then compares the result with the branch's schema file.
  class Check
    class Failed < StandardError; end

    def initialize(repository, database, config, downs)
      @repository = repository
      @database = database
      @config = config
      @downs = downs
      @problems = []
    end

    # Sentences, each with its diff or error, about what is wrong. Empty when nothing is.
    def problems
      head = @repository.head_schema(@database)
      return [ "#{@database.schema} is gone, so there is nothing to compare the migrations with." ] unless head

      Scratch.open(@config, File.join(@repository.root, @database.migrations)) { |scratch| check(scratch, head) }
      @problems
    end

    private

    def check(scratch, head)
      @scratch = scratch
      versions = @repository.added_versions(@database)
      @name = scratch.create(@repository.base_schema(@database))
      scratch.forget(@name, versions)
      scratch.create_schemas(@name, @repository.schemas_before(@database))
      versions.each { |version| step(version) }
      compare_with(head)
    rescue Failed => e
      @problems << e.message
    end

    def step(version)
      before = @scratch.dump(@name)
      run(:up, version)
      after = @scratch.dump(@name)
      return unless rolled_back?(version, after)

      expect_rolled_back(version, before)
      run(:up, version)
      expect_same(after, "Migration #{version} gives something else when it runs again after its down. " \
                         "Make its up give the same then.")
    end

    def expect_rolled_back(version, before)
      return expect_kept(version, before) if @downs.keeps.key?(version)

      expect_same(before, "Migration #{version} does not roll back to what was there before it. Make its down undo " \
                          "what its up does. A down that keeps a record table of old values on purpose, or has " \
                          "nothing to undo, stays as it is: add the version with the reason under " \
                          "down_keeps_structure in #{DOWNS}. Never drop a record of old values to pass this.")
    end

    def expect_kept(version, before)
      return if difference(before, @scratch.dump(@name), "before", "after")

      @problems << "Migration #{version} is listed under down_keeps_structure in #{DOWNS}, but its down leaves the " \
                   "structure as it was before. Delete its line."
    end

    def run(direction, version)
      @scratch.migrate(@name, direction, version)
    rescue StandardError => e
      raise Failed, "Migration #{version} of #{@database.migrations} failed on its way #{direction}:\n#{reason_of(e)}"
    end

    # Rolls a migration back. False when it refuses, as its line on the list allows.
    def rolled_back?(version, after)
      @scratch.migrate(@name, :down, version)
      unlisted_success(version)
      true
    rescue StandardError => e
      raise Failed, down_failure(version, e) unless allowed_refusal?(version, e)

      expect_same(after, "Migration #{version} changes the structure before its down refuses. Refuse first.")
      false
    end

    def unlisted_success(version)
      return unless @downs.refuses.key?(version)

      @problems << "Migration #{version} is listed under down_refuses in #{DOWNS}, but it rolls back. Delete its line."
    end

    def allowed_refusal?(version, error)
      @downs.refuses.key?(version) && error.cause.is_a?(ActiveRecord::IrreversibleMigration)
    end

    def down_failure(version, error)
      "Migration #{version} of #{@database.migrations} failed on its way down:\n#{reason_of(error)}\n" \
        "Fix its down. If it refuses on purpose, raise ActiveRecord::IrreversibleMigration with a message and add " \
        "its version with the reason under down_refuses in #{DOWNS}."
    end

    # Migrator wraps a migration's error in one that says all later migrations were cancelled.
    def reason_of(error)
      (error.cause || error).message
    end

    def expect_same(expected, problem)
      difference = difference(expected, @scratch.dump(@name), "before", "after")
      @problems << "#{problem}\n#{difference}" if difference
    end

    def compare_with(head)
      difference = difference(head, @scratch.dump(@name), @database.schema, "what the migrations give")
      return unless difference

      @problems << "#{@database.schema} is not what the base's schema and the new migrations give (- is in the " \
                   "file, + is what they give). Add the missing migration, or run the migrations on a database at " \
                   "the base and commit the dump.\n#{difference}"
    end

    # The unified diff of two structures, nil when they are the same.
    def difference(expected, actual, expected_label, actual_label)
      return if ColumnOrder.like(expected, actual) == expected

      expected, actual = [ expected, actual ].map { |schema| @scratch.normalize(schema) }
      actual = ColumnOrder.like(expected, actual)
      diff(expected, actual, expected_label, actual_label) if expected != actual
    end

    def diff(expected, actual, expected_label, actual_label)
      Tempfile.create("expected") do |first|
        Tempfile.create("actual") do |second|
          first.write(expected)
          second.write(actual)
          [ first, second ].each(&:flush)
          Open3.capture2("diff", "-u", "-L", expected_label, "-L", actual_label, first.path, second.path).first
        end
      end
    end
  end
end
