# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/mutation_check/preflight")

# The checks made before mutant starts.
RSpec.describe MutationCheck::Preflight do
  def problems(**options)
    described_class.new(**{ jobs: 1, constants: [] }.merge(options)).problems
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
end
