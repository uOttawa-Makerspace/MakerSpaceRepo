# frozen_string_literal: true

module MutationCheck
  # What a run needs, checked in the booted test application before mutant starts: each worker's database
  # (config/mutant_hooks.rb: worker N uses the test database's name with N + 1 appended) and the constants of the
  # changed methods, as mutant resolves them. A missing database would make every mutant of that worker count as
  # surviving. Files under lib/ are not autoloaded, so they are required first.
  class Preflight
    def initialize(jobs:, constants:, requires:)
      @jobs = jobs
      @constants = constants
      @requires = requires
    end

    def problems
      @requires.each { |path| require path }
      [ missing_databases, unknown_constants ].compact
    end

    private

    def missing_databases
      missing = worker_databases - existing_databases
      "Missing test database #{missing.join(', ')} (RAILS_ENV=test bundle exec rake parallel:setup)." if missing.any?
    end

    def unknown_constants
      unknown = @constants.reject(&:safe_constantize)
      "The application cannot load #{unknown.join(', ')}." if unknown.any?
    end

    # Those of the workers after the first, whose database is the one the application is connected to.
    def worker_databases
      base = ActiveRecord::Base.connection_db_config.database
      (2..@jobs).map { |number| "#{base}#{number}" }
    end

    def existing_databases
      ActiveRecord::Base.connection.select_values("SELECT datname FROM pg_database")
    end
  end
end
