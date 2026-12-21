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

# A mutation can break an example's cleanup and leave committed rows in the worker's database,
# and before(:suite) refuses to start on such a database. Clear them before each mutation, in the
# process that is about to run its specs, and record where they were found: an earlier mutation on
# the same worker (or an interrupted run) left them, the one named is merely the next to run. Mutant
# captures the stderr of its worker and kill processes, so the line is appended to a log file
# (tmp/mutant_cleared_rows.log, or MUTANT_CLEARED_ROWS_LOG) that survives the run.
clear_leftover_rows = lambda do |mutation:|
  require Rails.root.join("spec/support/committed_rows_guard").to_s
  cleared = CommittedRowsGuard.clear_stale_rows
  next if cleared.empty?

  listed = cleared.map { |table, n| "#{table} (#{n})" }.join(", ")
  log = ENV.fetch("MUTANT_CLEARED_ROWS_LOG") { Rails.root.join("tmp/mutant_cleared_rows.log").to_s }
  line = "removed rows an earlier run left in the test database, found before #{mutation.identification}: #{listed}"
  File.open(log, "a") { |file| file.puts line }
end

hooks.register(:mutation_insert_pre, &clear_leftover_rows)
