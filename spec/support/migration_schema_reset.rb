# frozen_string_literal: true

# Migration specs change the schema inside the example's transaction. The rollback puts the database back, but
# three caches still describe the changed schema: the columns each model read, each pool's schema cache, and the
# statements each connection prepared (PostgreSQL refuses a prepared plan whose result type changed). After every
# example under spec/migrations, whatever its type, and once the transaction has rolled back, all three are
# dropped, so later specs in the same process read the real schema. PooledStatements explains how the pool's
# other connections are reset safely.
RSpec.configure do |config|
  config.define_derived_metadata(file_path: %r{/spec/migrations/}) { |metadata| metadata[:changes_schema] = true }

  config.around(:each, :changes_schema) do |example|
    example.run
  ensure
    PooledStatements.reset
    ActiveRecord::Base.connection_handler.connection_pool_list(:all).each { |pool| pool.schema_cache.clear! }
    ActiveRecord::Base.descendants.each(&:reset_column_information)
  end
end
