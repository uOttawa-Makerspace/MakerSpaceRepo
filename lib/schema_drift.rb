# frozen_string_literal: true

require "open3"
require "securerandom"
require "tempfile"
require "yaml"
require_relative "schema_drift/repository"
require_relative "schema_drift/column_order"
require_relative "schema_drift/scratch"
require_relative "schema_drift/check"

# Whether a branch's schema files are what its migrations give: the schema file of the merge base plus the
# migrations the branch adds, run on scratch databases, must dump as the branch's schema file, and each of those
# migrations must roll back to what was there before it. bin/schema-drift runs it ("Schema checks" in
# doc/maintenance.md).
#
# Only the structure is compared: the scratch databases hold no rows, so what a migration does to stored data is
# still rehearsed on a copy of a backup.
module SchemaDrift
  DOWNS = "config/schema_drift_down.yml"

  # The migrations whose down does not undo their up on purpose, each as { version => reason }: those that refuse to
  # roll back, and those whose down ends well and leaves what up made.
  Downs = Struct.new(:refuses, :keeps)

  # problems fail the check; notes are reported without failing it.
  Result = Struct.new(:problems, :notes)

  module_function

  # `config` is the test database's configuration hash. Its server and user are used; the database itself is not
  # touched, only the scratch databases are named after it.
  def run(repository, config)
    result = Result.new([], repository.notes)
    downs = listed_downs(repository.root)
    repository.changed.each do |database|
      result.problems.concat(Check.new(repository, database, config, downs).problems)
    end
    result
  end

  def listed_downs(root)
    path = File.join(root, DOWNS)
    lists = (File.exist?(path) ? YAML.safe_load_file(path) : nil).to_h
    Downs.new(*%w[down_refuses down_keeps_structure].map { |kind| reasoned(lists[kind].to_h) })
  end

  # A line without a reason allows nothing.
  def reasoned(lines)
    lines.to_h { |version, reason| [ Integer(version), reason.to_s ] }.reject { |_, reason| reason.strip.empty? }
  end
end
