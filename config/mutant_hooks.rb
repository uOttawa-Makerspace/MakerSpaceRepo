# Loaded by mutant (config/mutant.yml). Each mutant worker process runs the specs
# against its own test database, the way parallel_tests does: worker 0 keeps the
# checkout's database (makerspacerepo_test<suffix>), worker N uses the same name
# with N + 1 appended (TEST_ENV_NUMBER "2", "3", ...). Those databases are the
# ones bin/parallel_rspec sets up (bundle exec rake parallel:setup).
worker_database = lambda do |index:|
  next if index.zero?

  ENV["TEST_ENV_NUMBER"] = (index + 1).to_s
  config = ActiveRecord::Base.connection_db_config.configuration_hash
  ActiveRecord::Base.establish_connection(config.merge(database: "#{config.fetch(:database)}#{index + 1}"))
end

hooks.register(:mutation_worker_process_start, &worker_database)
hooks.register(:test_worker_process_start, &worker_database)
