# frozen_string_literal: true

# Captures the SQL statements a block runs, and counts them, so a spec can assert that a page's
# query count does not grow with its rows.
#
# capture_queries { ... } returns the SQL strings, in order. By default schema lookups and
# transaction bookkeeping (payload names in IGNORED_NAMES) and cached hits are left out.
#   ignore: payload names to skip (pass [] to keep everything, %w[SCHEMA] to keep transactions)
#   cached: true keeps cached hits as well
# count_queries { ... } is capture_queries(...).size and takes the same options.
# Filters on the SQL text (a table, a statement kind) stay in the spec: capture_queries.grep(/.../).
module QueryCounter
  IGNORED_NAMES = %w[SCHEMA TRANSACTION].freeze

  def capture_queries(ignore: IGNORED_NAMES, cached: false, &block)
    statements = []
    collector = lambda do |*, payload|
      next if ignore.include?(payload[:name]) || (payload[:cached] && !cached)

      statements << payload[:sql]
    end
    ActiveSupport::Notifications.subscribed(collector, "sql.active_record", &block)
    statements
  end

  def count_queries(**, &) = capture_queries(**, &).size
end

RSpec.configure { |config| config.include QueryCounter }
