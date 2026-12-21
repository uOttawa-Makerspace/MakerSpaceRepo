# Every job task quote has a price: job_task_quotes.price becomes NOT NULL. The model already requires
# one and the quote total adds it.
#
# Quotes without a price are counted first and the migration refuses to run while any exist; they are
# never repaired or removed automatically. A CHECK is added NOT VALID, validated on its own (writes keep
# flowing), then the column is set NOT NULL, which Postgres accepts without another table scan because
# the validated CHECK already proves it, and the now redundant CHECK is dropped. No DDL transaction wraps
# the migration, so each step commits alone and a stopped run can be started again. Every step waits at
# most a few seconds for its lock, so a long transaction cannot queue quote writes behind a deploy.
class RequirePriceOnJobTaskQuotes < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  CHECK_NAME = "job_task_quotes_price_null_check".freeze
  CHECK = "price IS NOT NULL".freeze

  def up
    refuse_quotes_without_price
    unless check_constraint_exists?(:job_task_quotes, name: CHECK_NAME)
      with_lock_timeout { add_check_constraint :job_task_quotes, CHECK, name: CHECK_NAME, validate: false }
    end
    with_lock_timeout { validate_check_constraint :job_task_quotes, name: CHECK_NAME }
    with_lock_timeout { change_column_null :job_task_quotes, :price, false }
    with_lock_timeout { remove_check_constraint :job_task_quotes, name: CHECK_NAME }
  end

  def down
    with_lock_timeout { change_column_null :job_task_quotes, :price, true }
    with_lock_timeout { remove_check_constraint :job_task_quotes, name: CHECK_NAME, if_exists: true }
  end

  private

  def refuse_quotes_without_price
    count = select_value("SELECT COUNT(*) FROM job_task_quotes WHERE price IS NULL").to_i
    return if count.zero?

    raise "#{count} job_task_quotes rows have no price. Nothing was changed. " \
          "Decide what to do with those quotes, then run the migration again."
  end

  def with_lock_timeout
    transaction do
      execute "SET LOCAL lock_timeout = '5s'"
      yield
    end
  end
end
