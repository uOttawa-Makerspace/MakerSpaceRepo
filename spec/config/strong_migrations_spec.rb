# frozen_string_literal: true

require "rails_helper"

# strong_migrations is on for the migrations newer than config/initializers/strong_migrations.rb says.
RSpec.describe "Migrations that are unsafe while the app serves" do
  let(:connection) { ActiveRecord::Base.connection }
  let(:newer) { StrongMigrations.start_after + 1 }

  before { connection.create_table(:strong_migration_widgets) { |t| t.string :name } }

  # A migration of the given version whose method `name` is `body`.
  def made_up(version, body: "remove_column :strong_migration_widgets, :name", name: "up")
    migration = Class.new(ActiveRecord::Migration[8.1])
    migration.class_eval("def #{name}\n#{body}\nend", __FILE__, __LINE__)
    migration.new("ChangeWidgets", version)
  end

  def up(migration)
    ActiveRecord::Migration.suppress_messages { migration.migrate(:up) }
  end

  def down(migration)
    ActiveRecord::Migration.suppress_messages { migration.migrate(:down) }
  end

  def table?(name = :strong_migration_widgets)
    connection.table_exists?(name)
  end

  def name_column?
    connection.column_exists?(:strong_migration_widgets, :name)
  end

  it "stops one that removes a column, and leaves the column" do
    expect { up(made_up(newer)) }.to raise_error(StrongMigrations::UnsafeMigration, /ignored_columns/)
    expect(name_column?).to be(true)
  end

  it "stops one that renames a column" do
    migration = made_up(newer, body: "rename_column :strong_migration_widgets, :name, :title")

    expect { up(migration) }.to raise_error(StrongMigrations::UnsafeMigration, /Renaming a column/)
    expect(name_column?).to be(true)
  end

  it "stops one that would overwrite the empty values of a column it makes required" do
    migration = made_up(newer, body: "change_column_null :strong_migration_widgets, :name, false, \"x\"")

    expect { up(migration) }.to raise_error(StrongMigrations::UnsafeMigration, /keeps no record of which rows/)
  end

  it "lets one through that was written before the check" do
    up(made_up(StrongMigrations.start_after))

    expect(name_column?).to be(false)
  end

  it "lets one through that says it is safe" do
    up(made_up(newer, body: "safety_assured { remove_column :strong_migration_widgets, :name }"))

    expect(name_column?).to be(false)
  end

  it "lets through what only locks a small table for a moment, and SQL it cannot read" do
    up(made_up(newer, body: <<~RUBY))
      add_column :strong_migration_widgets, :token, :uuid, default: -> { "gen_random_uuid()" }
      add_index :strong_migration_widgets, :name
      add_unique_constraint :strong_migration_widgets, :token
      add_check_constraint :strong_migration_widgets, "name <> ''", name: "widgets_name_filled"
      change_column_null :strong_migration_widgets, :name, false
      execute "UPDATE strong_migration_widgets SET name = 'x'"
    RUBY

    expect(connection.index_exists?(:strong_migration_widgets, :name)).to be(true)
  end

  describe "dropping a table" do
    let(:drop) { "drop_table :strong_migration_widgets" }

    it "is stopped, and the table stays" do
      expect { up(made_up(newer, body: drop)) }
        .to raise_error(StrongMigrations::UnsafeMigration, /may use the table or schema/)
      expect(table?).to be(true)
    end

    it "is stopped for a join table too" do
      up(made_up(newer, body: "create_join_table :strong_migration_widgets, :strong_migration_tags"))
      migration = made_up(newer, body: "drop_join_table :strong_migration_widgets, :strong_migration_tags")

      expect { up(migration) }.to raise_error(StrongMigrations::UnsafeMigration, /may use the table/)
      expect(table?(:strong_migration_tags_widgets)).to be(true)
    end

    it "is stopped for a schema, with all its tables" do
      connection.create_schema("strong_migration_archive")

      expect { up(made_up(newer, body: "drop_schema \"strong_migration_archive\"")) }
        .to raise_error(StrongMigrations::UnsafeMigration, /table or schema/)
      expect(connection.schema_exists?("strong_migration_archive")).to be(true)
    end

    it "goes through when it says it is safe" do
      up(made_up(newer, body: "safety_assured { #{drop} }"))

      expect(table?).to be(false)
    end

    it "goes through in a migration written before the check" do
      up(made_up(StrongMigrations.start_after, body: drop))

      expect(table?).to be(false)
    end

    it "goes through on the way down, which rolls a new table back" do
      migration = made_up(newer, body: "create_table :strong_migration_tags", name: "change")
      up(migration)

      down(migration)

      expect(table?(:strong_migration_tags)).to be(false)
    end
  end

  describe "one run by hand in a spec" do
    let(:folder) { Dir.mktmpdir("strong_migrations_spec") }
    let(:file) { File.join(folder, "db/migrate/#{newer}_drop_spec_widget_name.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, <<~RUBY)
        class DropSpecWidgetName < ActiveRecord::Migration[8.1]
          def up = remove_column(:strong_migration_widgets, :name)
        end
      RUBY
      load file
    end

    after do
      Object.send(:remove_const, :DropSpecWidgetName)
      FileUtils.remove_entry(folder)
    end

    it "has the version of its file, so a newer one is checked as on a deploy" do
      migration = DropSpecWidgetName.new

      expect(migration.version).to eq(newer)
      expect { up(migration) }.to raise_error(StrongMigrations::UnsafeMigration)
    end
  end
end
