# frozen_string_literal: true

# A spec runs a migration with `Migration.new`, which has no version, so strong_migrations would check it however
# old it is. A deploy gives each migration the version in its file name: give it the same here.
#
# One difference is left: `revert OldMigration` inside a newer migration builds OldMigration without a version, so
# on a deploy what it undoes is checked, while here it has its file's version and passes. bin/schema-drift runs
# such a migration as a deploy does.
module MigrationVersionFromFileName
  def initialize(name = self.class.name, version = nil)
    super(name, version || version_in_file_name)
  end

  private

  def version_in_file_name
    file = self.class.name && Object.const_source_location(self.class.name)&.first
    file.to_s[%r{/db/\w*migrate/(\d+)_}, 1]&.to_i
  end
end

ActiveRecord::Migration.prepend(MigrationVersionFromFileName)
