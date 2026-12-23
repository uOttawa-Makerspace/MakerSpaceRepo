# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/mutation_check/preflight")

# The checks made before mutant starts.
RSpec.describe MutationCheck::Preflight do
  def problems(**options)
    described_class.new(**{ jobs: 1, constants: [], requires: [] }.merge(options)).problems
  end

  it "passes when the worker databases exist and the classes load" do
    expect(problems(constants: [ "User", "MutationCheck::Preflight" ],
      requires: [ Rails.root.join("lib/mutation_check/preflight").to_s ])).to be_empty
  end

  it "names the databases of workers that have none" do
    base = ActiveRecord::Base.connection_db_config.database

    expect(problems(jobs: 99).first).to include("Missing test database", "#{base}99")
  end

  it "names the classes the application cannot load" do
    expect(problems(constants: [ "User", "NoSuchThing" ])).to eq([ "The application cannot load NoSuchThing." ])
  end

  it "loads the files it is given before it looks for their constants" do
    Tempfile.create([ "preflight_required", ".rb" ]) do |file|
      file.write("module PreflightSpecRequired; end\n")
      file.close

      expect(problems(constants: [ "PreflightSpecRequired" ], requires: [ file.path ])).to be_empty
    ensure
      Object.send(:remove_const, :PreflightSpecRequired) if defined?(PreflightSpecRequired)
    end
  end

  it "lists every class it cannot load" do
    expect(problems(constants: %w[NoSuchThing NorThis])).to eq([ "The application cannot load NoSuchThing, NorThis." ])
  end

  it "accepts the worker databases the server lists" do
    allow(ActiveRecord::Base.connection_db_config).to receive(:database).and_return("nothing_here")
    allow(ActiveRecord::Base.connection).to receive(:select_values)
      .with(/\bpg_database\b/).and_return(%w[nothing_here nothing_here2])

    expect(problems(jobs: 2)).to be_empty
  end

  it "looks for worker N under the database's name with N + 1 appended" do
    allow(ActiveRecord::Base.connection_db_config).to receive(:database).and_return("nothing_here")

    expect(problems(jobs: 3).first).to include("nothing_here2, nothing_here3 (RAILS_ENV=test")
  end
end
