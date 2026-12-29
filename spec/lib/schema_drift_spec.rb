# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/schema_drift")

# bin/schema-drift on made-up repositories: a git repository of a few files, and real scratch databases.
RSpec.describe SchemaDrift do
  # The scratch databases are reached through connections of their own, which must not be held in a transaction
  # (some migrations build an index concurrently). Nothing is written to the test database.
  self.use_transactional_tests = false

  let(:root) { Dir.mktmpdir("schema_drift_spec") }
  # of the database this process is connected to: each worker of a mutation run has its own
  let(:config) { ActiveRecord::Base.connection_db_config.configuration_hash }

  # Every example drops what it made. A mutant may leave databases behind, and one that is killed for taking too long
  # does; thousands of mutants would fill the server's disk. So this worker's go before and after each example.
  before { drop_left_databases }

  after do
    FileUtils.remove_entry(root)
    expect(drop_left_databases).to eq([])
  end

  def drop_left_databases
    connection = ActiveRecord::Base.connection
    left = made_here(connection.select_values("SELECT datname FROM pg_database"))
    left.each { |name| connection.execute("DROP DATABASE #{connection.quote_table_name(name)} WITH (FORCE)") }
  end

  # The scratch databases made for this worker's test database, by the whole name: another checkout's test databases
  # may be named after this one's. A mutant may change the 16 random characters by some.
  def made_here(names) = names.grep(/\A#{Regexp.escape(SchemaDrift::Scratch.prefix(config[:database]))}\h{14,}\z/)

  def schema(version, body)
    "ActiveRecord::Schema[8.1].define(version: #{version}) do\n" \
      "  enable_extension \"pg_catalog.plpgsql\"\n\n#{body}end\n"
  end

  def widgets(*lines)
    "  create_table \"widgets\", force: :cascade do |t|\n" \
      "#{lines.map { |line| "    #{line}\n" }.join}  end\n"
  end

  let(:name_column) { 't.string "name", null: false' }
  let(:state_column) { 't.string "state", default: "new", null: false' }
  # loading a schema file and dumping it again spells this one differently
  let(:state_check) do
    "t.check_constraint \"state::text = ANY (ARRAY['new'::character varying, 'old'::character varying]::text[])\", " \
      "name: \"widgets_state_check\""
  end
  let(:base_widgets) { widgets(name_column, state_column, state_check) }
  let(:base_schema) { schema("2020_01_01_000000", base_widgets) }

  def write(path, content)
    file = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, content)
  end

  def git(*args)
    author = [ "-c", "user.name=spec", "-c", "user.email=spec@example.com" ]
    out, status = Open3.capture2e("git", *author, *args, chdir: root)
    raise out unless status.success?
  end

  # Commits `files` as the branch `base` of a new repository.
  def commit_base(files = { "db/schema.rb" => base_schema })
    files.each { |path, content| write(path, content) }
    git("init", "-q")
    git("add", "-A")
    git("commit", "-q", "-m", "base")
    git("branch", "base")
  end

  def migration(version, name, up_body:, down_body: nil)
    write("db/migrate/#{version}_#{name.underscore}.rb", <<~RUBY)
      class #{name} < ActiveRecord::Migration[8.1]
        def up
          #{up_body}
        end

        def down
          #{down_body}
        end
      end
    RUBY
  end

  def add_size(up_body: "add_column :widgets, :size, :integer", down_body: "remove_column :widgets, :size")
    migration(20_200_201_000_000, "AddSizeToWidgets", up_body:, down_body:)
  end

  def head_schema(*lines, version: "2020_02_01_000000", more: "")
    write("db/schema.rb", schema(version, widgets(*lines) + more))
  end

  def run
    described_class.run(SchemaDrift::Repository.new(root, "base"), config)
  end

  describe "a branch whose schema file is what its migrations give" do
    before { commit_base }

    it "passes, also with the new column elsewhere in the file and the constraint spelled as a first dump spells it" do
      add_size
      head_schema(name_column, 't.integer "size"', state_column, state_check)

      expect(run.problems).to eq([])
    end

    it "passes for a migration that re-adds on the way down what it removed" do
      migration(20_200_201_000_000, "RemoveStateCheck",
                up_body: 'remove_check_constraint :widgets, name: "widgets_state_check"',
                down_body: "add_check_constraint :widgets, \"state IN ('new', 'old')\", name: \"widgets_state_check\"")
      head_schema(name_column, state_column)

      expect(run.problems).to eq([])
    end
  end

  describe "a schema file the migrations do not give" do
    before { commit_base }

    it "names a table no migration makes, without a migration in the branch" do
      head_schema(name_column, state_column, state_check, version: "2020_01_01_000000",
                  more: "\n  create_table \"gadgets\", force: :cascade do |t|\n  end\n")

      problem = run.problems.sole
      expect(problem).to start_with("db/schema.rb is not what the base's schema and the new migrations give")
      expect(problem).to include("-  create_table \"gadgets\"")
    end

    it "names an index the file lacks, with the lines as they are" do
      add_size(up_body: "add_column :widgets, :size, :integer\n    add_index :widgets, :size",
               down_body: "remove_column :widgets, :size")
      head_schema(name_column, state_column, state_check, 't.integer "size"')

      expect(run.problems.sole).to include("+    t.index [\"size\"], name: \"index_widgets_on_size\"")
    end

    it "names a column of another type" do
      add_size
      head_schema(name_column, state_column, state_check, 't.string "size"')

      expect(run.problems.sole).to include("-    t.string \"size\"", "+    t.integer \"size\"")
    end

    it "says so when the schema file is gone" do
      FileUtils.rm(File.join(root, "db/schema.rb"))

      expect(run.problems.sole).to start_with("db/schema.rb is gone")
    end
  end

  # config/initializers/strong_migrations.rb: it checks a migration newer than the ones written before it.
  describe "a migration that strong_migrations stops" do
    let(:version) { StrongMigrations.start_after + 1 }

    before do
      commit_base
      head_schema(state_column, state_check, version: version.to_s.sub(/\A(\d{4})(\d\d)(\d\d)/, '\1_\2_\3_'))
    end

    def remove_name(up_body)
      migration(version, "RemoveWidgetName", up_body:, down_body: "add_column :widgets, :name, :string, null: false")
    end

    it "fails with the gem's message" do
      remove_name("remove_column :widgets, :name")

      expect(run.problems.sole).to include("failed on its way up", "Dangerous operation detected", "ignored_columns")
    end

    it "passes when it says it is safe" do
      remove_name("safety_assured { remove_column :widgets, :name }")

      expect(run.problems).to eq([])
    end
  end

  describe "rolling back" do
    before do
      commit_base
      head_schema(name_column, state_column, state_check, 't.integer "size"')
    end

    it "names the migration that leaves something behind on its way down" do
      add_size(up_body: "add_column :widgets, :size, :integer\n    add_index :widgets, :name",
               down_body: "remove_column :widgets, :size")
      head_schema(name_column, state_column, state_check, 't.integer "size"',
                  't.index ["name"], name: "index_widgets_on_name"')

      problems = run.problems
      expect(problems.first).to start_with("Migration 20200201000000 does not roll back")
      expect(problems.first).to include("+    t.index [\"name\"]")
    end

    it "names the migration that gives something else the second time it runs" do
      flag = File.join(root, "ran")
      add_size(up_body: "add_column :widgets, :size, (File.exist?(#{flag.inspect}) ? :string : :integer)\n" \
                   "    FileUtils.touch(#{flag.inspect})")
      head_schema(name_column, state_column, state_check, 't.string "size"')

      expect(run.problems.first).to start_with("Migration 20200201000000 gives something else when it runs again")
    end

    it "fails on a down that raises" do
      add_size(down_body: "remove_column :widgets, :nothing")

      problem = run.problems.sole
      expect(problem).to start_with("Migration 20200201000000 of db/migrate failed on its way down")
      expect(problem).to include("nothing", "config/schema_drift_down.yml")
      expect(problem).not_to include("later migrations canceled")
    end

    it "fails on an up that raises" do
      add_size(up_body: 'raise "no rows to move"')

      expect(run.problems.sole).to eq("Migration 20200201000000 of db/migrate failed on its way up:\nno rows to move")
    end

    context "when a down refuses on purpose" do
      let(:refusal) { 'raise ActiveRecord::IrreversibleMigration, "the sizes would be lost"' }

      def list(lines)
        write("config/schema_drift_down.yml", "down_refuses:\n  #{lines}")
      end

      it "fails without a line on the list" do
        add_size(down_body: refusal)

        expect(run.problems.sole).to include("failed on its way down", "the sizes would be lost")
      end

      it "passes with its line, and goes on to the migrations after it" do
        add_size(down_body: refusal)
        migration(20_200_301_000_000, "IndexWidgetSizes", up_body: "add_index :widgets, :size", down_body: "")
        list("20200201000000: the sizes would be lost\n")

        problems = run.problems

        expect(problems.first).to start_with("Migration 20200301000000 does not roll back")
        expect(problems.last).to start_with("Migration 20200301000000 of db/migrate failed on its way up")
      end

      it "takes no line without a reason" do
        add_size(down_body: refusal)
        list("20200201000000:\n")

        expect(run.problems.sole).to include("failed on its way down")
      end

      it "takes no line for a down that fails in another way" do
        add_size(down_body: "remove_column :widgets, :nothing")
        list("20200201000000: the sizes would be lost\n")

        expect(run.problems.sole).to include("failed on its way down")
      end

      it "fails when the down changed the structure before refusing" do
        add_size(down_body: "remove_column :widgets, :size\n    #{refusal}")
        write("db/migrate/20200201000000_add_size_to_widgets.rb",
              File.read(File.join(root, "db/migrate/20200201000000_add_size_to_widgets.rb"))
                  .sub("def up", "disable_ddl_transaction!\n\n  def up"))
        list("20200201000000: the sizes would be lost\n")

        expect(run.problems.first)
          .to start_with("Migration 20200201000000 changes the structure before its down refuses")
      end

      it "fails for a line whose migration rolls back after all" do
        add_size
        list("20200201000000: the sizes would be lost\n")

        expect(run.problems.sole)
          .to include("is listed under down_refuses in config/schema_drift_down.yml", "Delete its line")
      end
    end
  end

  describe "a down that keeps what up made" do
    let(:archive_up) do
      "create_table :size_records, if_not_exists: true do |t|\n      t.integer :size\n    end"
    end

    before do
      commit_base
      records = "\n  create_table \"size_records\", force: :cascade do |t|\n    t.integer \"size\"\n  end\n"
      write("db/schema.rb", schema("2020_02_01_000000", "#{base_widgets}#{records}"))
    end

    def list(line)
      write("config/schema_drift_down.yml", "down_keeps_structure:\n  #{line}\n")
    end

    it "fails without a line, pointing at the list and not at dropping the record" do
      add_size(up_body: archive_up, down_body: "")

      expect(run.problems.first)
        .to include("does not roll back", "down_keeps_structure", "Never drop a record of old values")
    end

    it "passes with its line when up runs again and gives the same" do
      add_size(up_body: archive_up, down_body: "")
      list('20200201000000: "keeps the record of the old sizes"')

      expect(run.problems).to eq([])
    end

    it "passes an empty down after a constraint is validated" do
      migration(20_200_201_000_000, "ValidateSizeCheck", up_body: 'validate_check_constraint :widgets, name: "sized"',
                                                         down_body: "")
      not_valid = "  add_check_constraint \"widgets\", \"name IS NOT NULL\", name: \"sized\", validate: false\n"
      write("db/schema.rb", schema("2020_01_01_000000", "#{base_widgets}#{not_valid}"))
      git("commit", "-q", "-am", "not valid")
      git("branch", "-f", "base")
      head_schema(name_column, state_column, state_check, 't.check_constraint "name IS NOT NULL", name: "sized"')
      list('20200201000000: "a validated constraint stays validated"')

      expect(run.problems).to eq([])
    end

    it "still fails when up cannot run again" do
      add_size(up_body: "create_table :size_records do |t|\n      t.integer :size\n    end", down_body: "")
      list('20200201000000: "keeps the record of the old sizes"')

      expect(run.problems.sole).to include("failed on its way up", "size_records")
    end

    it "still fails when down raises" do
      add_size(up_body: archive_up, down_body: 'raise "no"')
      list('20200201000000: "keeps the record of the old sizes"')

      expect(run.problems.sole).to include("failed on its way down")
    end

    it "fails for a line whose down puts the structure back" do
      add_size
      head_schema(name_column, state_column, state_check, 't.integer "size"')
      list('20200201000000: "keeps the record of the old sizes"')

      expect(run.problems.sole).to include("leaves the structure as it was before. Delete its line")
    end
  end

  describe "the archive schema" do
    let(:record) { "execute \"CREATE TABLE archive.old_names AS SELECT id, name FROM widgets\"" }

    before { commit_base }

    it "is there for a migration that writes a record table to it" do
      migration(20_200_201_000_000, "RecordNames", up_body: record,
                                                   down_body: 'execute "DROP TABLE archive.old_names"')
      head_schema(name_column, state_column, state_check)

      expect(run.problems).to eq([])
    end

    it "is left for the migration that makes it, when the branch adds that one" do
      migration(20_261_116_200_000, "MakeTheArchive", up_body: 'execute "CREATE SCHEMA archive"',
                                                      down_body: 'execute "DROP SCHEMA archive"')
      head_schema(name_column, state_column, state_check, version: "2026_11_16_200000")

      expect(run.problems).to eq([])
    end
  end

  describe "the other databases" do
    let(:cache_schema) { schema("1", "  create_table \"entries\", force: :cascade do |t|\n  end\n") }

    before { commit_base("db/schema.rb" => base_schema, "db/cache_schema.rb" => cache_schema) }

    it "are compared the same way, also one without migrations" do
      write("db/cache_schema.rb", cache_schema.sub("do |t|\n", "do |t|\n    t.string \"key\"\n"))

      expect(run.problems.sole).to start_with("db/cache_schema.rb is not what")
    end

    it "start from nothing when the base has no schema file" do
      jobs = "  create_table \"jobs\", force: :cascade do |t|\n  end\n"
      write("db/queue_schema.rb", schema("2020_02_01_000000", jobs))
      write("db/queue_migrate/20200201000000_create_jobs.rb", <<~RUBY)
        class CreateJobs < ActiveRecord::Migration[8.1]
          def change
            create_table :jobs
          end
        end
      RUBY

      expect(run.problems).to eq([])
    end
  end

  # Each database has migrations of its own, and their versions say nothing about one another.
  it "runs only a database's own folder of migrations, also when another folder has the same version" do
    commit_base("db/schema.rb" => base_schema, "db/queue_schema.rb" => schema("1", ""))
    add_size
    head_schema(name_column, state_column, state_check, 't.integer "size"')
    write("db/queue_schema.rb", schema("2020_02_01_000000", "  create_table \"jobs\", force: :cascade do |t|\n  end\n"))
    write("db/queue_migrate/20200201000000_create_jobs.rb", <<~RUBY)
      class CreateJobs < ActiveRecord::Migration[8.1]
        def change
          create_table :jobs
        end
      end
    RUBY

    expect(run.problems).to eq([])
  end

  describe "what changed" do
    let(:old) { "db/migrate/20200101000000_old.rb" }

    before { commit_base("db/schema.rb" => base_schema, old => "# old\n", "db/seeds.rb" => "") }

    it "is nothing without a change under db/" do
      write("app.rb", "")
      repository = SchemaDrift::Repository.new(root, "base")

      expect(repository).not_to be_db_changed
      expect(run.to_a).to eq([ [], [] ])
    end

    it "leaves the databases alone for another file under db/" do
      write("db/seeds.rb", "1\n")
      repository = SchemaDrift::Repository.new(root, "base")

      expect(repository).to be_db_changed
      expect(repository.changed).to eq([])
    end

    it "notes a migration of the base that was changed or deleted, without failing" do
      write(old, "# changed\n")

      result = run
      expect(result.notes.sole).to start_with("#{old} is a migration of the base that was changed or deleted")
      expect(result.problems).to eq([])
    end

    it "takes a renamed migration as one deleted and one added, and says it runs again" do
      git("mv", old, "db/migrate/20200301000000_old.rb")
      repository = SchemaDrift::Repository.new(root, "base")

      expect(repository.added_versions(repository.changed.sole)).to eq([ 20_200_301_000_000 ])
      expect(repository.notes.first).to start_with("#{old} was renamed to db/migrate/20200301000000_old.rb")
      expect(repository.notes.last).to start_with("#{old} is a migration of the base that was changed or deleted")
    end

    it "says why when git cannot answer" do
      expect { SchemaDrift::Repository.new(root, "no-such-ref") }
        .to raise_error(SchemaDrift::Repository::Error, /git merge-base failed/)
    end
  end

  describe "the scratch databases" do
    def existing(names)
      ActiveRecord::Base.connection.select_values(
        ActiveRecord::Base.sanitize_sql([ "SELECT datname FROM pg_database WHERE datname IN (?)", names ])
      )
    end

    it "are dropped also when the check fails, and the test database stays connected" do
      name = nil
      expect do
        SchemaDrift::Scratch.open(config, root) do |scratch|
          name = scratch.create
          raise "stopped"
        end
      end.to raise_error("stopped")

      expect(name).to start_with("#{config[:database].last(40)}_drift_")
      expect(existing([ name ])).to eq([])
      expect(ActiveRecord::Base.connection.current_database).to eq(config[:database])
    end

    it "are told from another worker's and from another checkout's test databases" do
      name = nil
      SchemaDrift::Scratch.open(config, root) { |scratch| name = scratch.create }
      others = [ config[:database], "#{config[:database]}_drift_12", "#{name}_2", name.sub("_drift_", "2_drift_") ]

      expect(made_here([ name, *others ])).to eq([ name ])
    end

    it "are named after the end of a long test database's name, where the worker's number is" do
      prefix = SchemaDrift::Scratch.prefix("#{'a' * 60}_12")

      expect(prefix).to eq("#{'a' * 37}_12_drift_")
      expect(prefix.size + 16).to eq(63)
    end

    it "drops the others when one cannot be dropped, and says which is left" do
      names = []
      scratch = SchemaDrift::Scratch.new(config, root)
      2.times { names << scratch.create }
      failing = true
      allow(scratch).to receive(:drop).and_wrap_original do |drop, name|
        raise ActiveRecord::StatementInvalid, "busy" if failing && name == names.first

        drop.call(name)
      end

      expect { scratch.drop_all }.to output(/could not drop the scratch database #{names.first}: busy/).to_stderr
      expect(existing(names)).to eq([ names.first ])

      failing = false
      scratch.drop_all
      expect(existing(names)).to eq([])
    end
  end

  describe SchemaDrift::ColumnOrder, mutant_expression: "SchemaDrift::ColumnOrder*" do
    def table(*lines)
      "  create_table \"a\", force: :cascade do |t|\n#{lines.map { |line| "    #{line}\n" }.join}  end\n"
    end

    let(:foreign_key) { "  add_foreign_key \"a\", \"c\"\n" }
    let(:model) { "#{table('t.string "z"', 't.string "b"', 't.index ["z"]')}#{foreign_key}" }

    it "puts the columns in the order of the other schema and leaves the other lines where they are" do
      schema = "#{table('t.string "b"', 't.string "z"', 't.index ["z"]')}#{foreign_key}"

      expect(described_class.like(model, schema)).to eq(model)
    end

    it "puts more than two columns in that order, wherever each one stands" do
      names = %w[z b m a k]
      columns = names.map { |name| "t.string \"#{name}\"" }

      expect(described_class.like(table(*columns), table(*columns.rotate(2)))).to eq(table(*columns))
    end

    it "does so in every table, with the columns the other lacks as they stand to each other" do
      other = table('t.string "y"', 't.string "x"').sub('"a"', '"b"')
      swapped = table('t.string "x"', 't.string "y"').sub('"a"', '"b"')
      added = %w[k j i h g f e d].map { |name| "t.integer \"#{name}\"" }
      schema = "#{table('t.string "b"', *added, 't.string "z"')}#{swapped}"

      expect(described_class.like("#{model}#{other}", schema))
        .to eq("#{table('t.string "z"', 't.string "b"', *added)}#{other}")
    end

    it "puts a column the other lacks last, and keeps a table it lacks as it is" do
      unknown = "  create_table \"x\" do |t|\n    t.string \"d\"\n    t.string \"c\"\n  end\n"
      schema = "#{table('t.integer "new"', 't.string "b"', 't.string "z"')}#{unknown}"

      expect(described_class.like(model, schema))
        .to eq("#{table('t.string "z"', 't.string "b"', 't.integer "new"')}#{unknown}")
    end
  end

  # Not for mutation runs: the script reads the code from the file, so it never sees a mutant, and it goes on making
  # databases when the run that started it is killed.
  describe "bin/schema-drift", mutant: false do
    before do
      FileUtils.mkdir_p([ File.join(root, "bin"), File.join(root, "lib") ])
      FileUtils.cp(Rails.root.join("bin/schema-drift"), File.join(root, "bin"))
      FileUtils.cp_r([ Rails.root.join("lib/schema_drift.rb"), Rails.root.join("lib/schema_drift") ],
                     File.join(root, "lib"))
      commit_base
    end

    # Started as a CI step starts it. `bundle exec` hands the bundle it has set up to every Ruby under it, in these
    # variables; without them the script has to set it up by itself.
    def script(*args, env: {})
      plain = Bundler.unbundled_env
      own = %w[BUNDLER_SETUP GEM_HOME GEM_PATH RUBYOPT].index_with { |name| plain[name] }
      env = own.merge("GITHUB_STEP_SUMMARY" => nil).merge(env)
      Open3.capture2e(env, RbConfig.ruby, "bin/schema-drift", *args, chdir: root)
    end

    it "ends well with a sentence when nothing under db/ changed" do
      output, status = script("base")

      expect(status.exitstatus).to eq(0)
      expect(output).to include("Nothing under db/ changed since base: nothing to check.")
    end

    it "ends well with a sentence when no schema file or migration changed" do
      write("db/seeds.rb", "")

      expect(script("base").first).to include("No schema file or migration changed since base")
    end

    describe "after a comparison" do
      before do
        # the app's own environment, so the script works on the test environment's server from the made-up repository
        write("config/environment.rb", "require #{Rails.root.join('config/environment').to_s.inspect}\n")
        add_size
      end

      it "ends 0 and says what it checked" do
        head_schema(name_column, state_column, state_check, 't.integer "size"')

        output, status = script("base")

        expect(output).to include("db/schema.rb (new migrations: 1): what the migrations since base give")
        expect(status.exitstatus).to eq(0)
      end

      it "ends 1 and names the difference" do
        head_schema(name_column, state_column, state_check)

        output, status = script("base")

        expect(output).to include("db/schema.rb is not what", "+    t.integer \"size\"")
        expect(status.exitstatus).to eq(1)
      end
    end

    it "refuses a deployed environment" do
      output, status = script("base", env: { "RAILS_ENV" => "production" })

      expect(status.exitstatus).to eq(1)
      expect(output).to include("Only in the test environment")
    end

    it "fails for a base git does not know" do
      output, status = script("no-such-ref")

      expect(status.exitstatus).to eq(1)
      expect(output).to include("git merge-base failed")
    end
  end
end
